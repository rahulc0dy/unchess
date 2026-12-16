class_name CloudSync
extends RefCounted
## Keeps one account's progress on the accounts service. The phone's save is
## the working copy; the account keeps a copy with a revision number. Device
## settings (the "settings" section) never leave the phone.

signal synced_from_other_device

var api: AccountApi
var uid := ""
var cfg_path := ""
var debounce_s := 2.0
var _push_queued := false


func _init(p_api: AccountApi, p_uid: String, p_cfg_path: String) -> void:
	api = p_api
	uid = p_uid
	cfg_path = p_cfg_path


## The account keeps the newest games and coin records only, so a long
## history stays under the service's 64 KB limit (a full phone save is ~100 KB).
const CLOUD_GAMES := 20
const CLOUD_TRANSACTIONS := 100


## What goes to the server: the save without device settings, history trimmed.
static func cloud_doc(data: Dictionary) -> Dictionary:
	var d := data.duplicate(true)
	d.erase("settings")
	if d.get("games") is Array:
		d.games = (d.games as Array).slice(-CLOUD_GAMES)
	if d.get("transactions") is Array:
		d.transactions = (d.transactions as Array).slice(-CLOUD_TRANSACTIONS)
	return d


func revision() -> int:
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	return int(cf.get_value("sync", "revision_" + uid, 0))


func set_revision(r: int) -> void:
	var cf := ConfigFile.new()
	cf.load(cfg_path)
	cf.set_value("sync", "revision_" + uid, r)
	cf.save(cfg_path)


## Takes the account's copy. "" | no_save | bad_save | no_network | no_session | server_error
func pull(backend: LocalBackend) -> String:
	var r := await api.request(HTTPClient.METHOD_GET, "/v1/save")
	match int(r.status):
		200:
			if not backend.adopt(r.body.get("data")):
				return "bad_save"
			set_revision(int(r.body.get("revision", 0)))
			return ""
		404:
			return "no_save"
	return _failure(r)


## Sends the phone's copy. "" | conflict (the account's copy was newer and is
## now on the phone) | too_large | no_network | no_session | server_error
func push(backend: LocalBackend) -> String:
	var r := await api.request(HTTPClient.METHOD_PUT, "/v1/save", {"base_revision": revision(), "data": cloud_doc(backend.data)})
	match int(r.status):
		200:
			set_revision(int(r.body.get("revision", 0)))
			return ""
		409:
			if backend.adopt(r.body.get("data")):
				set_revision(int(r.body.get("revision", 0)))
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
