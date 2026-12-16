class_name CloudSync
extends RefCounted
## Keeps one account's progress on the accounts service. The phone's save is
## the working copy; the account keeps a copy with a revision number. Device
## settings (the "settings" section) never leave the phone.
##
## Each CloudSync belongs to one account and one session, captured when it is
## made: a push still pending after a sign-out or an account switch uses that
## account's own session, never the one now in use.
##
## Changes made on this phone are "unsent" until a push succeeds (recorded in
## the account file, so it survives a restart). Unsent changes are always sent
## before anything is taken from the server; the server's copy wins only when
## another device saved first.

signal synced_from_other_device

## The account keeps the newest games and coin records only, and long games
## lose their move lists first, so the copy stays under the service's 64 KB
## limit (CLOUD_BUDGET leaves room for the request around it).
const CLOUD_GAMES := 20
const CLOUD_TRANSACTIONS := 100
const CLOUD_BUDGET := 56000

var api: AccountApi
var uid := ""
var session := ""
var cfg_path := ""
var debounce_s := 2.0
var _push_queued := false
var _edits := 0


func _init(p_api: AccountApi, p_uid: String, p_cfg_path: String) -> void:
	api = p_api
	uid = p_uid
	session = p_api.session
	cfg_path = p_cfg_path


## What goes to the server: the save without device settings, history trimmed
## to fit (newest kept).
static func cloud_doc(data: Dictionary) -> Dictionary:
	var d := data.duplicate(true)
	d.erase("settings")
	if d.get("games") is Array:
		d.games = (d.games as Array).slice(-CLOUD_GAMES)
	if d.get("transactions") is Array:
		d.transactions = (d.transactions as Array).slice(-CLOUD_TRANSACTIONS)
	var games: Array = d.games if d.get("games") is Array else []
	var i := 0
	while _size(d) > CLOUD_BUDGET and i < games.size() - 1:      # oldest first, never the newest
		if games[i] is Dictionary:
			(games[i] as Dictionary).erase("pgn")
		i += 1
	while _size(d) > CLOUD_BUDGET and games.size() > 1:
		games.pop_front()
	return d


static func _size(d: Dictionary) -> int:
	return JSON.stringify(d).to_utf8_buffer().size()


func _read(key: String, default):
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	return cf.get_value("sync", key + "_" + uid, default)


func _write(key: String, value) -> void:
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	cf.set_value("sync", key + "_" + uid, value)
	cf.save(cfg_path)


func revision() -> int:
	return int(_read("revision", 0))


func set_revision(r: int) -> void:
	_write("revision", r)


## This phone has changes the account hasn't got yet.
func is_dirty() -> bool:
	return bool(_read("unsent", false))


func mark_dirty() -> void:
	_edits += 1
	if not is_dirty():
		_write("unsent", true)


func _clear_dirty() -> void:
	_write("unsent", false)


## Brings the phone and the account level. Unsent changes are pushed first;
## otherwise the account's copy is taken if it is newer.
## "" | no_save | bad_save | conflict | no_network | no_session | server_error
func pull(backend: LocalBackend) -> String:
	if is_dirty():
		return await push(backend)
	var r := await api.request(HTTPClient.METHOD_GET, "/v1/save", null, session)
	match int(r.status):
		200:
			if is_dirty():                     # changed on this phone while asking
				return await push(backend)
			var rev := int(r.body.get("revision", 0))
			if rev == revision():
				return ""
			if not backend.adopt(r.body.get("data")):
				return "bad_save"
			set_revision(rev)
			return ""
		404:
			return "no_save"
	return _failure(r)


## Sends the phone's copy. "" | conflict (the account's copy was newer and is
## now on the phone) | too_large | no_network | no_session | server_error
func push(backend: LocalBackend) -> String:
	var edits := _edits
	var r := await api.request(HTTPClient.METHOD_PUT, "/v1/save", {"base_revision": revision(), "data": cloud_doc(backend.data)}, session)
	match int(r.status):
		200:
			set_revision(int(r.body.get("revision", 0)))
			if _edits == edits:
				_clear_dirty()
			return ""
		409:
			if backend.adopt(r.body.get("data")):
				set_revision(int(r.body.get("revision", 0)))
				_clear_dirty()
				synced_from_other_device.emit()
			return "conflict"
		413:
			return "too_large"
	return _failure(r)


## Pushes once after a burst of changes settles. Returns push()'s answer, or
## "queued" when a push was already on its way.
func push_soon(backend: LocalBackend) -> String:
	if _push_queued:
		return "queued"
	_push_queued = true
	await Engine.get_main_loop().create_timer(debounce_s).timeout
	_push_queued = false
	return await push(backend)


static func _failure(r: Dictionary) -> String:
	match int(r.status):
		0:
			return "no_network"
		401:
			return "no_session"
	return "server_error"
