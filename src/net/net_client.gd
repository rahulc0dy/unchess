class_name NetClient
extends RefCounted
## The app's connection to the game server. A plain object driven by
## poll(now_ms) (the Online autoload polls it every frame; tests poll it
## directly). It keeps the guest token in a private file, says hello, keeps the
## connection alive with pings and reconnects with back-off when it drops.

signal status_changed(status: String)        # offline | connecting | online
signal message(msg: Dictionary)              # every server message after welcome
signal ticket_refused                        # the server didn't accept our account ticket
signal welcomed(msg: Dictionary)             # the server accepted our hello

const PING_MS := 20000
const SILENCE_MS := 50000                    # no word from the server: reconnect
const CONNECT_TIMEOUT_MS := 10000
const BACKOFF_MS: Array[int] = [500, 1000, 2000, 4000, 8000, 15000]

var url := ""
var debug_build := OS.is_debug_build()
var name := "Guest"
var token_path := "user://online.cfg"
var ticket := ""                             # account ticket for the next hello (used once)
## Signed in: queued messages wait until the server welcomes us as the account
## ("u:" id), never going out as a throwaway guest it mistook us for.
var expect_account := false
var guest_id := ""
var status := "offline"
var last_error := ""

var _ws: WebSocketPeer
var _want := false
var _attempt := 0
var _retry_at := -1
var _started_ms := 0
var _last_in_ms := 0
var _last_ping_ms := 0
var _welcomed := false
var _outbox: Array[String] = []              # sent once welcomed
var _closing: Array[WebSocketPeer] = []      # polled until their last messages are out
var _close_at := 0                           # close_soon(): when to give up waiting for the server


## Starts (or keeps) a connection. Returns false if the address is not allowed.
func open(server_url: String, now_ms: int) -> bool:
	if not Protocol.url_allowed(server_url, debug_build):
		last_error = "insecure_url"
		return false
	if server_url != url:
		_reset()
	url = server_url
	_want = true
	if _ws == null:
		_connect(now_ms)
	return true


func close() -> void:
	_want = false
	_close_at = 0
	_reset()
	_set_status("offline")


## Closes once the server has had time to act on what was just sent. (A message
## that reaches Godot's WebSocket in the same read as the close is discarded,
## so closing straight after "leave" would lose it.) The server's "closed"
## reply closes at once.
func close_soon(now_ms: int, wait_ms := 1000) -> void:
	_want = false
	if _ws == null:
		close()
		return
	_close_at = now_ms + wait_ms


func is_online() -> bool:
	return status == "online"


func send(t: String, fields := {}) -> void:
	var text := Protocol.encode(t, fields)
	if _welcomed and _ws and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(text)
	elif _outbox.size() < 8:
		_outbox.append(text)


func create(mode: String, tc: String, color: String) -> void:
	send("create", {"mode": mode, "tc": tc, "color": color})


func join(code: String) -> void:
	send("join", {"code": Protocol.normalize_code(code)})


func command(cmd: Dictionary) -> void:
	send("cmd", {"cmd": cmd})


func clear_outbox() -> void:
	_outbox.clear()


# ---------------------------------------------------------------- polling

func poll(now_ms: int) -> void:
	for c in _closing.duplicate():
		c.poll()
		if c.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			_closing.erase(c)
	if _close_at > 0 and now_ms >= _close_at:
		close()
		return
	if _ws == null:
		if _want and _retry_at >= 0 and now_ms >= _retry_at:
			_connect(now_ms)
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_CONNECTING:
		if now_ms - _started_ms > CONNECT_TIMEOUT_MS:
			_lost(now_ms)
		return
	if st == WebSocketPeer.STATE_CLOSED:
		_lost(now_ms)
		return
	if st != WebSocketPeer.STATE_OPEN:
		return
	if _last_in_ms == 0:
		_last_in_ms = now_ms
		_last_ping_ms = now_ms
		_ws.send_text(Protocol.encode("hello", _hello_fields()))
	while _ws and _ws.get_available_packet_count() > 0:
		var pkt := _ws.get_packet()
		_last_in_ms = now_ms
		var msg := Protocol.parse(pkt.get_string_from_utf8(), Protocol.MAX_SERVER_MESSAGE_BYTES, Protocol.MAX_SERVER_DEPTH)
		if not msg.is_empty():
			_receive(msg, now_ms)
	if _ws == null:
		return
	if now_ms - _last_in_ms > SILENCE_MS:
		_lost(now_ms)
	elif _welcomed and now_ms - _last_ping_ms > PING_MS:
		_last_ping_ms = now_ms
		_ws.send_text(Protocol.encode("ping"))


func _hello_fields() -> Dictionary:
	var f := {"v": Protocol.VERSION, "name": name}
	if ticket != "":
		f.ticket = ticket
	var tok := _load_token()
	if tok != "":
		f.token = tok
	return f


func _receive(msg: Dictionary, now_ms: int) -> void:
	match str(msg.t):
		"welcome":
			if Protocol.valid_token(msg.get("token")):
				_save_token(msg.token)
			guest_id = str(msg.get("id", ""))
			ticket = ""
			_welcomed = true
			_attempt = 0
			_set_status("online")
			if not expect_account or guest_id.begins_with("u:"):
				for text in _outbox:
					_ws.send_text(text)
				_outbox.clear()
			welcomed.emit(msg)
		"pong":
			pass
		"closed":
			message.emit(msg)
			if _close_at > 0:
				close()
				return
		"error":
			var code := str(msg.get("code", ""))
			last_error = code
			if code in ["update_required", "replaced"]:
				_want = false             # don't fight: the user must act
			if code == "bad_ticket":
				_refuse_ticket()
			message.emit(msg)
		_:
			message.emit(msg)
	if _ws and _ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		_lost(now_ms)


func _connect(now_ms: int) -> void:
	_reset()
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 512 * 1024
	_ws.max_queued_packets = 256
	var tls: TLSOptions = TLSOptions.client() if url.begins_with("wss://") else null
	_started_ms = now_ms
	_retry_at = -1
	_set_status("connecting")
	if _ws.connect_to_url(url, tls) != OK:
		_lost(now_ms)


func _lost(now_ms: int) -> void:
	if _ws and _ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		# the reason survives even when the server's last message did not
		match _ws.get_close_reason():
			"version":
				last_error = "update_required"
				_want = false
			"replaced":
				last_error = "replaced"
				_want = false
			"bad_ticket":
				if ticket != "":
					_refuse_ticket()
	_reset()
	if _want:
		_retry_at = now_ms + BACKOFF_MS[mini(_attempt, BACKOFF_MS.size() - 1)]
		_attempt += 1
		_set_status("connecting")
	else:
		_set_status("offline")


func _refuse_ticket() -> void:
	last_error = "bad_ticket"
	ticket = ""
	_want = false                 # the owner decides what to do next
	ticket_refused.emit()


func _reset() -> void:
	if _ws:
		_ws.close(1000)
		if _ws.get_ready_state() == WebSocketPeer.STATE_CLOSING and _closing.size() < 4:
			_closing.append(_ws)
	_ws = null
	_welcomed = false
	_last_in_ms = 0


func _set_status(s: String) -> void:
	if s != status:
		status = s
		status_changed.emit(s)


# ---------------------------------------------------------------- token

func _load_token() -> String:
	var cf := ConfigFile.new()
	if cf.load(token_path) != OK:
		return ""
	var tok = cf.get_value("guest", "token", "")
	return tok if Protocol.valid_token(tok) else ""


func _save_token(tok: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("guest", "token", tok)
	cf.save(token_path)


func forget_identity() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(token_path))
