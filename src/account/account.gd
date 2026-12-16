extends Node
## Autoload "Account": signing in with Google, the username, and which save
## file the phone plays from.
##
## The phone keeps one guest save plus one save per account. Signing in moves
## the guest's progress into the account (when the account is new, or when the
## player keeps this phone's progress), so the same coins can never go into two
## accounts. Signing out, a rejected session and deleting the account all put
## the phone back on the guest save.
##
## States: signed_out -> connecting -> (needs_username) -> (choose_progress) -> signed_in

signal state_changed(state: String)
signal progress_changed                  # the account's copy replaced what was on screen
signal synced_from_other_device

const API_SETTING := "online/api_url"
const CLIENT_SETTING := "online/google_web_client_id"
const DEV_API_FILE := "user://online_api.cfg"        # debug builds only

var cfg_path := "user://account.cfg"
var guest_save := "user://save.json"
var save_prefix := "user://save_"
var backup_prefix := "user://save_backup_"

var state := "signed_out"
var uid := ""
var username := ""
var api: AccountApi
var provider: SignInProvider
var sync: CloudSync

## Bumped whenever the phone signs out or a sign-in fails: anything that was
## waiting on the network for the earlier account drops its result.
var _gen := 0
var retry_s := 30.0                      # unsent progress is retried this often
var _retry_queued := false

var _has_save := false                   # during sign-in: the account already has progress
var _account_doc := {}                   # during choose_progress: the account's copy
var _account_rev := 0


func _ready() -> void:
	if Protocol.running_as_server():
		return
	api = AccountApi.new(self)
	api.base_url = api_url()
	provider = AndroidSignIn.new() if OS.get_name() == "Android" else SignInProvider.new()
	if not _under_test():
		restore()          # before the first screen draws: it must show the account's save


static func _under_test() -> bool:
	var script: Script = Engine.get_main_loop().get_script()
	return script != null and script.resource_path.begins_with("res://tests/")


## The accounts service address: the project setting, or (debug builds only)
## one set in Profile for testing against this computer.
func api_url() -> String:
	if OS.is_debug_build():
		var cf := ConfigFile.new()
		if cf.load(DEV_API_FILE) == OK and str(cf.get_value("api", "url", "")) != "":
			return str(cf.get_value("api", "url", ""))
	return str(ProjectSettings.get_setting(API_SETTING, ""))


func set_dev_api_url(u: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("api", "url", u.strip_edges())
	cf.save(DEV_API_FILE)
	api.base_url = api_url()


func web_client_id() -> String:
	return str(ProjectSettings.get_setting(CLIENT_SETTING, ""))


func is_signed_in() -> bool:
	return state == "signed_in"


func save_path() -> String:
	return (save_prefix + uid + ".json") if state == "signed_in" else guest_save


# ---------------------------------------------------------------- launch

## A stored session signs in straight away from the account's save on this
## phone (works offline); the account's copy is fetched in the background.
func restore() -> void:
	var cf := ConfigFile.new()
	if cf.load(cfg_path) != OK:
		return
	var session := str(cf.get_value("account", "session", ""))
	var id := str(cf.get_value("account", "uid", ""))
	var name := str(cf.get_value("account", "username", ""))
	if session == "" or id == "" or name == "":
		return
	api.session = session
	uid = id
	username = name
	_enter_signed_in()
	var g := _gen
	await get_tree().process_frame          # the network part can wait for the first screen
	var e := await sync.pull(Services.backend)   # sends unsent changes first
	if g != _gen:
		return
	match e:
		"no_session":
			_drop_session()
		"":
			progress_changed.emit()
		"no_save":
			_push_now()
		"no_network", "server_error":
			_schedule_retry()


# ---------------------------------------------------------------- signing in

## Returns "" when the flow moved on (needs_username, choose_progress or
## signed_in), else why it stopped: cancelled, no_account, unavailable,
## google_error, no_network, signups_paused, server_error.
func sign_in() -> String:
	if state != "signed_out":
		return "busy"
	_set_state("connecting")
	var n := await api.request(HTTPClient.METHOD_POST, "/v1/auth/nonce")
	if int(n.status) != 200 or str(n.body.get("nonce", "")) == "":
		return _fail(_error_of(n))
	var proof: Dictionary = await provider.sign_in(web_client_id(), str(n.body.nonce))
	if not proof.get("ok", false):
		var why := str(proof.get("error", "error"))
		return _fail(why if why in ["cancelled", "no_account", "unavailable"] else "google_error")
	var r: Dictionary
	if proof.get("kind") == "dev":
		r = await api.request(HTTPClient.METHOD_POST, "/v1/auth/dev", {"name": str(proof.get("name", ""))})
	else:
		r = await api.request(HTTPClient.METHOD_POST, "/v1/auth/google", {"id_token": str(proof.get("id_token", ""))})
	if int(r.status) != 200:
		var e := _error_of(r)
		return _fail("google_error" if e in ["bad_token", "bad_nonce"] else e)
	var user: Dictionary = r.body.get("user", {}) if r.body.get("user") is Dictionary else {}
	api.session = str(r.body.get("session", ""))
	uid = str(user.get("id", ""))
	username = str(user.get("username")) if user.get("username") is String else ""
	_has_save = bool(r.body.get("has_save", false))
	if api.session == "" or uid == "":
		return _fail("server_error")
	if username == "":
		_set_state("needs_username")
		return ""
	return await _progress_step()


## "" | invalid_username | reserved_username | username_taken | username_set |
## no_network | server_error
func choose_username(name: String) -> String:
	if state != "needs_username":
		return "busy"
	var r := await api.request(HTTPClient.METHOD_POST, "/v1/me/username", {"username": name.strip_edges()})
	if int(r.status) == 200:
		username = str(r.body.get("username", name))
		return await _progress_step()
	if int(r.status) == 401:
		_drop_session()
	return _error_of(r)


## The player backed out of choosing a username.
func cancel_sign_in() -> void:
	if state in ["needs_username", "choose_progress"]:
		await sign_out()


## For the choice sheet: {account: {level, coins}, phone: {level, coins}}.
func progress_choice() -> Dictionary:
	var phone := LocalBackend.new(guest_save)
	phone.load()
	var acc: Dictionary = _account_doc.get("user", {})
	return {
		"account": {"level": int(acc.get("level", 1)), "coins": int(acc.get("coins", 0))},
		"phone": {"level": int(phone.data.user.level), "coins": int(phone.data.user.coins)},
	}


## keep_phone false: play from the account's progress (the guest save stays).
## keep_phone true: this phone's progress replaces the account's; the account's
## copy is kept on the phone as a backup file.
func resolve_progress(keep_phone: bool) -> String:
	if state != "choose_progress":
		return "busy"
	if not keep_phone:
		var b := _account_backend()
		if not b.adopt(_account_doc):
			return _fail("server_error")
		sync.set_revision(_account_rev)
		return _finish()
	var backup := FileAccess.open(backup_prefix + str(int(Time.get_unix_time_from_system())) + ".json", FileAccess.WRITE)
	if backup:
		backup.store_string(JSON.stringify(_account_doc, "\t"))
		backup.close()
	var guest := LocalBackend.new(guest_save)
	guest.load()
	var e := await _upload_guest(guest, _account_rev)
	if e != "":
		return e if e in ["no_network", "conflict"] else _fail(e)
	_move_guest_into_account(guest)
	return _finish()


## Puts the guest's progress on the account over revision `base`. Never writes
## the server's answer into the guest save: on a conflict the account's newer
## copy becomes the one offered in the progress choice.
func _upload_guest(guest: LocalBackend, base: int) -> String:
	var r := await api.request(HTTPClient.METHOD_PUT, "/v1/save", {"base_revision": base, "data": CloudSync.cloud_doc(guest.data)})
	match int(r.status):
		200:
			sync.set_revision(int(r.body.get("revision", 0)))
			return ""
		409:
			if r.body.get("data") is Dictionary:
				_account_doc = r.body.data
				_account_rev = int(r.body.get("revision", 0))
				return "conflict"
			return "server_error"
		401:
			return "no_session"
		413:
			return "too_large"
		0:
			return "no_network"
	return "server_error"


func _progress_step() -> String:
	sync = CloudSync.new(api, uid, cfg_path)
	# Progress played on this phone for this account but never sent (offline,
	# then signed out) goes to the account before anything is taken from it.
	if FileAccess.file_exists(save_prefix + uid + ".json") and sync.is_dirty():
		var fe := await sync.push(_account_backend())
		if fe in ["no_network", "no_session", "server_error", "too_large"]:
			return _fail(fe)
		_has_save = true
	var guest := LocalBackend.new(guest_save)
	guest.load()
	if not _has_save:
		var e := await _upload_guest(guest, 0)
		if e == "":
			_move_guest_into_account(guest)
			return _finish()
		if e != "conflict":
			return _fail(e)
		_set_state("choose_progress")      # another phone saved first: the player chooses
		return ""
	var r := await api.request(HTTPClient.METHOD_GET, "/v1/save")
	if int(r.status) != 200 or not (r.body.get("data") is Dictionary):
		return _fail(_error_of(r) if int(r.status) != 200 else "server_error")
	_account_doc = r.body.data
	_account_rev = int(r.body.get("revision", 0))
	if guest.is_untouched():
		return await resolve_progress_silently()
	_set_state("choose_progress")
	return ""


func resolve_progress_silently() -> String:
	_set_state("choose_progress")
	return await resolve_progress(false)


func _account_backend() -> LocalBackend:
	var b := LocalBackend.new(save_prefix + uid + ".json")
	b.load()
	return b


## The guest's progress becomes the account's; the guest starts over.
func _move_guest_into_account(guest: LocalBackend) -> void:
	var b := _account_backend()
	b.adopt(CloudSync.cloud_doc(guest.data))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(guest_save))


func _finish() -> String:
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	cf.set_value("account", "session", api.session)
	cf.set_value("account", "uid", uid)
	cf.set_value("account", "username", username)
	cf.save(cfg_path)
	_account_doc = {}
	_enter_signed_in()
	return ""


func _enter_signed_in() -> void:
	if sync == null or sync.uid != uid or sync.session != api.session:
		sync = CloudSync.new(api, uid, cfg_path)
	if not sync.synced_from_other_device.is_connected(_on_synced_elsewhere):
		sync.synced_from_other_device.connect(_on_synced_elsewhere)
	_set_state("signed_in")
	Services.use_save(save_path())
	var b := Services.backend as LocalBackend
	b.lock_username(username)
	if not b.profile_changed.is_connected(_on_progress_saved):
		b.profile_changed.connect(_on_progress_saved)
	Online.ticket_source = game_ticket
	Online.set_account(uid)


func _on_progress_saved() -> void:
	if state != "signed_in" or sync == null:
		return
	var b := Services.backend as LocalBackend
	if b == null or b.path != save_path():
		return
	sync.mark_dirty()
	_push_later(b)


func _push_later(b: LocalBackend) -> void:
	var g := _gen
	var s := sync
	var e := await s.push_soon(b)
	if g != _gen:
		return                     # signed out or switched meanwhile: not ours to act on
	match e:
		"no_session":
			_drop_session()
		"no_network", "server_error":
			_schedule_retry()
		"":
			if s.is_dirty():       # changed again while sending
				_push_later(b)


func _push_now() -> void:
	if sync and Services.backend is LocalBackend:
		var g := _gen
		var e := await sync.push(Services.backend)
		if g != _gen:
			return
		if e == "no_session":
			_drop_session()
		elif e in ["no_network", "server_error"]:
			_schedule_retry()


## Tries unsent progress again later (offline, or the server was down).
func _schedule_retry() -> void:
	if _retry_queued:
		return
	_retry_queued = true
	var g := _gen
	await get_tree().create_timer(retry_s).timeout
	_retry_queued = false
	if g == _gen and state == "signed_in" and sync and sync.is_dirty() and Services.backend is LocalBackend:
		_push_later(Services.backend)


func _on_synced_elsewhere() -> void:
	progress_changed.emit()
	synced_from_other_device.emit()


# ---------------------------------------------------------------- signing out

## Signs out on this phone at once; then, with the old session, sends any
## unsent progress to the account and revokes the session on the server.
func sign_out() -> void:
	var s := api.session
	var old_sync := sync
	var b: LocalBackend = Services.backend as LocalBackend if state == "signed_in" else null
	_drop_session()
	if s == "":
		return
	if old_sync and b and old_sync.is_dirty():
		await old_sync.push(b)
	await api.request(HTTPClient.METHOD_POST, "/v1/auth/signout", null, s)


## Deletes the account and its progress everywhere. "" or why not.
func delete_account() -> String:
	if state != "signed_in":
		return "busy"
	var g := _gen
	var r := await api.request(HTTPClient.METHOD_DELETE, "/v1/me")
	if g != _gen:
		return "busy"
	if int(r.status) == 401:          # this session was revoked: the account is still there
		_drop_session()
		return "no_session"
	if int(r.status) != 200:
		return _error_of(r)
	var file := save_prefix + uid + ".json"
	_drop_session()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	return ""


## A ticket for the game server, or "" (signed out, offline, or rejected).
func game_ticket() -> String:
	if state != "signed_in":
		return ""
	var g := _gen
	var r := await api.request(HTTPClient.METHOD_POST, "/v1/game-ticket")
	if g != _gen:
		return ""                       # signed out or switched meanwhile
	if int(r.status) == 200:
		return str(r.body.get("ticket", ""))
	if int(r.status) == 401:
		_drop_session()
	return ""


## Forgets the session on this phone and goes back to the guest save.
func _drop_session() -> void:
	_gen += 1
	var b := Services.backend as LocalBackend
	if b and b.profile_changed.is_connected(_on_progress_saved):
		b.profile_changed.disconnect(_on_progress_saved)
	provider.sign_out()
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	if cf.has_section("account"):
		cf.erase_section("account")
	cf.save(cfg_path)
	api.session = ""
	uid = ""
	username = ""
	sync = null
	_account_doc = {}
	_set_state("signed_out")
	Services.use_save(guest_save)
	Online.set_account("")


func _fail(code: String) -> String:
	_gen += 1
	api.session = ""
	uid = ""
	username = ""
	sync = null
	_set_state("signed_out")
	return code


static func _error_of(r: Dictionary) -> String:
	if int(r.status) == 0:
		return "no_network"
	var e := str((r.body as Dictionary).get("error", ""))
	return e if e != "" else "server_error"


func _set_state(s: String) -> void:
	if s != state:
		state = s
		state_changed.emit(s)
