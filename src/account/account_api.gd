class_name AccountApi
extends RefCounted
## HTTP calls to the accounts service (api/). Every call resolves to
## {status, body}: status 0 means no answer (no network, timed out, or an
## address this build may not use); body is the JSON object, or {}.

## Long enough for a free Render instance to wake up (about 50 s).
const TIMEOUT_S := 70.0
const MAX_BODY := 262144

var base_url := ""
var session := ""
var timeout_s := TIMEOUT_S
var debug_build := OS.is_debug_build()
var _host: Node


func _init(host: Node) -> void:
	_host = host


## https anywhere; plain http only in debug builds, to this computer or the local network.
static func url_allowed(url: String, debug: bool) -> bool:
	if url.begins_with("https://"):
		return Protocol.url_allowed("wss://" + url.trim_prefix("https://"), debug)
	if url.begins_with("http://"):
		return Protocol.url_allowed("ws://" + url.trim_prefix("http://"), debug)
	return false


## as_session: send this session instead of the current one (a sync or a
## sign-out for an account the phone has already moved away from).
func request(method: HTTPClient.Method, path: String, body = null, as_session = null) -> Dictionary:
	if not url_allowed(base_url, debug_build) or not is_instance_valid(_host) or not _host.is_inside_tree():
		return {"status": 0, "body": {}}
	var req := HTTPRequest.new()
	req.timeout = timeout_s
	req.body_size_limit = MAX_BODY
	_host.add_child(req)
	var headers := PackedStringArray(["Accept: application/json"])
	if body != null:
		headers.append("Content-Type: application/json")
	var auth := str(as_session) if as_session is String else session
	if auth != "":
		headers.append("Authorization: Bearer " + auth)
	var err := req.request(base_url + path, headers, method, JSON.stringify(body) if body != null else "")
	if err != OK:
		req.queue_free()
		return {"status": 0, "body": {}}
	var res: Array = await req.request_completed
	req.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"status": 0, "body": {}}
	return {"status": int(res[1]), "body": _parse(res[3])}


static func _parse(raw: PackedByteArray) -> Dictionary:
	var text := raw.get_string_from_utf8()
	if raw.size() > MAX_BODY or Protocol._depth(text, Protocol.MAX_SERVER_DEPTH) > Protocol.MAX_SERVER_DEPTH:
		return {}
	var j := JSON.new()
	if j.parse(text) != OK or not (j.data is Dictionary):
		return {}
	return j.data
