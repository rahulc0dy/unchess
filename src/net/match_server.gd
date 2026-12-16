class_name MatchServer
extends RefCounted
## The online game server: anonymous guests, friend rooms by code, and the
## real GameMatch for every game. It is a plain object driven by poll(now_ms),
## so tests can run it in-process and control time.
##
## Security model, in short:
## - The client is never trusted. Seats come from the connection; every
##   command is checked by Protocol.sanitize_command and then by the rules.
## - Each player gets Protocol.view_for their seat (no seed, no deck order, no
##   opponent hand, Fog of War applied).
## - Guest tokens are 256-bit random; only their SHA-256 is kept.
## - Limits on message size, message rate, connections, handshake / hello /
##   idle time, new guests, room count and failed code guesses.

signal log_line(text: String)

## All limits in one place so tests can shrink the timings.
var limits := {
	"max_peers": 2000,
	"max_per_ip": 12,
	"handshake_ms": 8000,
	"hello_ms": 10000,
	"idle_ms": 75000,           # clients ping every 20 s
	"rate_burst": 30.0,
	"rate_per_s": 12.0,
	"max_packets_per_poll": 40,
	"max_outbound": 512 * 1024,
	"join_fails_per_conn": 6,   # per minute
	"join_fails_per_ip": 30,    # per minute (not behind a proxy)
	"join_fails_global": 600,   # per minute
	"new_guests_per_ip": 30,    # per hour (not behind a proxy)
	"new_guests_global": 600,   # per minute
	"max_rooms": 5000,
	"waiting_ms": 10 * 60 * 1000,
	"grace_ms": 60 * 1000,
	"over_ms": 10 * 60 * 1000,
	"guest_idle_ms": 24 * 3600 * 1000,
	"max_draw_offers": 3,
	"first_move_ms": 60 * 1000,
}
## Behind a reverse proxy every connection shares the proxy's address, so the
## per-address limits would lock everyone out. Set PROXIED=1 there; the
## per-connection, per-guest and server-wide limits still apply.
var proxied := false

var _tcp := TCPServer.new()
var _tls: TLSOptions = null
var _peers: Array[Peer] = []
## The secret shared with the accounts service. Empty: every ticket is refused.
var ticket_secret := PackedByteArray()
var _guests_by_hash := {}       # sha256(token) -> Guest
var _guests := {}               # guest id -> Guest
var _rooms := {}                # code -> NetRoom
var _ip_conns := {}             # ip -> open connection count
var _ip_join_fails := {}        # ip -> [ms]
var _ip_new_guests := {}        # ip -> [ms]
var _global_join_fails: Array[int] = []
var _global_new_guests: Array[int] = []
var _last_ms := -1
var _last_sweep_ms := 0


class Peer:
	var tcp: StreamPeerTCP
	var tls: StreamPeerTLS
	var ws: WebSocketPeer
	var ip := ""
	var opened_ms := 0
	var last_ms := 0
	var open := false
	var guest: Guest
	var tokens := 0.0
	var tokens_ms := 0
	var join_fails: Array[int] = []
	var closing_until := 0       # > 0 once close() was called


class Guest:
	var id := ""
	var token_hash := ""
	var name := "Guest"
	var peer: Peer
	var room := ""
	var last_ms := 0


# ---------------------------------------------------------------- lifecycle

func listen(port: int, bind := "*", tls: TLSOptions = null) -> Error:
	_tls = tls
	return _tcp.listen(port, bind)


func port() -> int:
	return _tcp.get_local_port()


func stop() -> void:
	for p in _peers:
		if p.ws:
			p.ws.close(1001, "server stopping")
	_peers.clear()
	_tcp.stop()


func room_count() -> int:
	return _rooms.size()


func peer_count() -> int:
	return _peers.size()


func poll(now_ms: int) -> void:
	var delta := 0 if _last_ms < 0 else maxi(0, now_ms - _last_ms)
	_last_ms = now_ms
	_accept(now_ms)
	for p in _peers.duplicate():
		_poll_peer(p, now_ms)
	_tick_rooms(delta, now_ms)
	if now_ms - _last_sweep_ms > 60000:
		_last_sweep_ms = now_ms
		_sweep(now_ms)


# ---------------------------------------------------------------- connections

func _accept(now_ms: int) -> void:
	var n := 0
	while _tcp.is_connection_available() and n < 32:
		n += 1
		var tcp := _tcp.take_connection()
		if tcp == null:
			break
		var ip := tcp.get_connected_host()
		if _peers.size() >= int(limits.max_peers) or (not proxied and int(_ip_conns.get(ip, 0)) >= int(limits.max_per_ip)):
			tcp.disconnect_from_host()
			continue
		var p := Peer.new()
		p.tcp = tcp
		p.ip = ip
		p.opened_ms = now_ms
		p.last_ms = now_ms
		p.tokens = float(limits.rate_burst)
		p.tokens_ms = now_ms
		if _tls:
			p.tls = StreamPeerTLS.new()
			if p.tls.accept_stream(tcp, _tls) != OK:
				tcp.disconnect_from_host()
				continue
		else:
			_start_ws(p)
		_ip_conns[ip] = int(_ip_conns.get(ip, 0)) + 1
		_peers.append(p)


func _start_ws(p: Peer) -> void:
	p.ws = WebSocketPeer.new()
	p.ws.inbound_buffer_size = 64 * 1024
	p.ws.outbound_buffer_size = int(limits.max_outbound) * 2
	p.ws.max_queued_packets = 64
	p.ws.accept_stream(p.tls if p.tls else p.tcp)


func _poll_peer(p: Peer, now_ms: int) -> void:
	if p.closing_until > 0:
		if p.ws:
			p.ws.poll()
		if p.ws == null or p.ws.get_ready_state() == WebSocketPeer.STATE_CLOSED or now_ms > p.closing_until:
			_drop(p, now_ms)
		return
	if p.ws == null:
		# TLS handshake still running
		p.tls.poll()
		var st := p.tls.get_status()
		if st == StreamPeerTLS.STATUS_CONNECTED:
			_start_ws(p)
		elif st != StreamPeerTLS.STATUS_HANDSHAKING or now_ms - p.opened_ms > int(limits.handshake_ms):
			_drop(p, now_ms)
		return
	p.ws.poll()
	var state := p.ws.get_ready_state()
	if state == WebSocketPeer.STATE_CONNECTING:
		if now_ms - p.opened_ms > int(limits.handshake_ms):
			_drop(p, now_ms)
		return
	if not p.open:
		p.open = true
		p.last_ms = now_ms
	# Read what arrived before a close too: a "leave" is often the last word.
	var n := 0
	while p.ws.get_available_packet_count() > 0 and p.closing_until == 0:
		n += 1
		if n > int(limits.max_packets_per_poll):
			break
		var pkt := p.ws.get_packet()
		if not p.ws.was_string_packet():
			_close(p, 1003, "text only", now_ms)
			return
		if pkt.size() > Protocol.MAX_MESSAGE_BYTES:
			_close(p, 1009, "too big", now_ms)
			return
		if not _spend(p, now_ms):
			_close(p, 1008, "slow down", now_ms)
			return
		p.last_ms = now_ms
		var msg := Protocol.parse(pkt.get_string_from_utf8())
		if msg.is_empty():
			_close(p, 1008, "bad message", now_ms)
			return
		_handle(p, msg, now_ms)
	if p.closing_until > 0:
		return
	if state != WebSocketPeer.STATE_OPEN:
		_drop(p, now_ms)
		return
	if p.guest == null and now_ms - p.opened_ms > int(limits.hello_ms):
		_close(p, 1008, "no hello", now_ms)
	elif now_ms - p.last_ms > int(limits.idle_ms):
		_close(p, 1000, "idle", now_ms)
	elif p.ws.get_current_outbound_buffered_amount() > int(limits.max_outbound):
		_close(p, 1008, "not reading", now_ms)


## Token bucket: rate_burst messages at once, refilled at rate_per_s.
func _spend(p: Peer, now_ms: int) -> bool:
	p.tokens = minf(float(limits.rate_burst), p.tokens + float(now_ms - p.tokens_ms) * float(limits.rate_per_s) / 1000.0)
	p.tokens_ms = now_ms
	if p.tokens < 1.0:
		return false
	p.tokens -= 1.0
	return true


func _close(p: Peer, code: int, reason: String, now_ms: int) -> void:
	if p.closing_until > 0:
		return
	p.closing_until = now_ms + 2000
	if p.ws:
		p.ws.close(code, reason)
	_detach(p, now_ms)


func _drop(p: Peer, now_ms: int) -> void:
	_detach(p, now_ms)
	if p.ws and p.ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		p.ws.close()
	if p.tcp:
		p.tcp.disconnect_from_host()
	var i := _peers.find(p)
	if i >= 0:
		_peers.remove_at(i)
		var c := int(_ip_conns.get(p.ip, 1)) - 1
		if c <= 0:
			_ip_conns.erase(p.ip)
		else:
			_ip_conns[p.ip] = c


## The connection is gone (or going): its guest becomes "away".
func _detach(p: Peer, now_ms: int) -> void:
	var g := p.guest
	p.guest = null
	if g == null or g.peer != p:
		return
	g.peer = null
	g.last_ms = now_ms
	var room: NetRoom = _rooms.get(g.room)
	if room == null:
		return
	var seat := room.seat_of(g.id)
	if room.state == "playing" and seat >= 0:
		room.away_until[seat] = now_ms + int(limits.grace_ms)
		_send_seat(room, room.other(seat), "presence", {"online": false, "grace_ms": int(limits.grace_ms)})


func _send(p: Peer, t: String, fields := {}) -> void:
	if p == null or p.ws == null or p.closing_until > 0 or p.ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	p.ws.send_text(Protocol.encode(t, fields))


func _send_seat(room: NetRoom, seat: int, t: String, fields := {}) -> void:
	var g: Guest = _guests.get(room.guests[seat])
	if g and g.peer:
		_send(g.peer, t, fields)


func _error(p: Peer, code: String) -> void:
	_send(p, "error", {"code": code})


# ---------------------------------------------------------------- messages

func _handle(p: Peer, msg: Dictionary, now_ms: int) -> void:
	var t: String = msg.t
	if p.guest == null:
		if t == "hello":
			_hello(p, msg, now_ms)
		else:
			_close(p, 1008, "hello first", now_ms)
		return
	match t:
		"ping":
			_send(p, "pong")
		"create":
			_create(p, msg, now_ms)
		"join":
			_join(p, msg, now_ms)
		"cancel":
			_cancel(p)
		"cmd":
			_command(p, msg, now_ms)
		"rematch":
			_rematch(p, now_ms)
		"leave":
			_leave(p.guest, now_ms)
			_send(p, "closed", {"reason": "left"})
		_:
			_close(p, 1008, "unknown message", now_ms)


func _hello(p: Peer, msg: Dictionary, now_ms: int) -> void:
	if not (msg.get("v") is float or msg.get("v") is int) or int(msg.v) != Protocol.VERSION:
		_error(p, "update_required")
		_close(p, 1008, "version", now_ms)
		return
	var g: Guest = null
	var new_token := ""
	if msg.has("ticket"):
		# A signed-in player: the accounts service vouches for the account.
		var who := Protocol.verify_ticket(msg.get("ticket"), ticket_secret, int(Time.get_unix_time_from_system()))
		if who.is_empty():
			_error(p, "bad_ticket")
			_close(p, 1008, "bad_ticket", now_ms)
			return
		var id := "u:" + str(who.uid)
		g = _guests.get(id)
		if g == null:
			g = Guest.new()
			g.id = id
			_guests[id] = g
		else:
			_guests_by_hash.erase(g.token_hash)    # a fresh ticket retires the old resume token
		new_token = Protocol.new_token()
		g.token_hash = Protocol.hash_token(new_token)
		_guests_by_hash[g.token_hash] = g
		g.name = str(who.name)
	var token = msg.get("token")
	if g == null and Protocol.valid_token(token):
		g = _guests_by_hash.get(Protocol.hash_token(token))
	if g == null:
		if not _may_add_guest(p.ip, now_ms):
			_error(p, "busy")
			_close(p, 1013, "busy", now_ms)
			return
		new_token = Protocol.new_token()
		g = Guest.new()
		g.id = Crypto.new().generate_random_bytes(8).hex_encode()
		g.token_hash = Protocol.hash_token(new_token)
		_guests_by_hash[g.token_hash] = g
		_guests[g.id] = g
	if not g.id.begins_with("u:"):
		g.name = Protocol.sanitize_name(msg.get("name"))    # accounts keep their username
	g.last_ms = now_ms
	if g.peer and g.peer != p:
		var old := g.peer
		_error(old, "replaced")
		g.peer = null                     # keep the seat: this is the same guest
		_close(old, 1000, "replaced", now_ms)
	g.peer = p
	p.guest = g
	var current: NetRoom = _rooms.get(g.room)
	var welcome := {"id": g.id, "room": current.state if current and current.seat_of(g.id) >= 0 else "none"}
	if new_token != "":
		welcome.token = new_token
	_send(p, "welcome", welcome)
	_resume(g, now_ms)


## A returning guest gets back whatever room they are in.
func _resume(g: Guest, now_ms: int) -> void:
	var room: NetRoom = _rooms.get(g.room)
	if room == null:
		g.room = ""
		return
	var seat := room.seat_of(g.id)
	if seat < 0:
		g.room = ""
		return
	room.names[seat] = g.name
	if room.state == "waiting":
		_send(g.peer, "created", {"code": room.code, "expires_in": maxi(0, room.expires_ms - now_ms)})
		return
	room.away_until[seat] = 0
	_send(g.peer, "start", _start_fields(room, seat, true))
	_send_seat(room, room.other(seat), "presence", {"online": true})


func _start_fields(room: NetRoom, seat: int, resumed: bool) -> Dictionary:
	var opp: Guest = _guests.get(room.guests[room.other(seat)])
	return {
		"seat": seat, "names": room.names.duplicate(), "mode": room.mode, "tc": room.tc,
		"rated": false, "view": room.view_for(seat), "resumed": resumed,
		"opponent_online": opp != null and opp.peer != null,
		"rematch": room.rematch[room.other(seat)],
	}


func _may_add_guest(ip: String, now_ms: int) -> bool:
	if not _window_ok(_global_new_guests, now_ms, 60000, int(limits.new_guests_global)):
		return false
	if not proxied:
		var a: Array[int] = _ip_new_guests.get(ip, [] as Array[int])
		if not _window_ok(a, now_ms, 3600 * 1000, int(limits.new_guests_per_ip)):
			return false
		a.append(now_ms)
		_ip_new_guests[ip] = a
	_global_new_guests.append(now_ms)
	return true


## Drops entries older than the window; true if fewer than `most` remain.
static func _window_ok(a: Array[int], now_ms: int, window_ms: int, most: int) -> bool:
	while not a.is_empty() and now_ms - a[0] > window_ms:
		a.pop_front()
	return a.size() < most


func _create(p: Peer, msg: Dictionary, now_ms: int) -> void:
	var g := p.guest
	var mode = msg.get("mode")
	var tc = msg.get("tc")
	var color = msg.get("color")
	if not (mode is String and mode in Protocol.MODES and tc is String and tc in TimeControls.ORDER and color is String and color in Protocol.COLORS):
		_error(p, "bad_request")
		return
	var current: NetRoom = _rooms.get(g.room)
	if current and current.state == "playing":
		_error(p, "in_game")
		return
	_leave(g, now_ms)
	if _rooms.size() >= int(limits.max_rooms):
		_error(p, "busy")
		return
	var room := NetRoom.new()
	room.code = _unused_code()
	room.mode = mode
	room.tc = tc
	var seat := 0
	if color == "black" or (color == "random" and (Crypto.new().generate_random_bytes(1)[0] & 1) == 1):
		seat = 1
	room.guests[seat] = g.id
	room.names[seat] = g.name
	room.expires_ms = now_ms + int(limits.waiting_ms)
	_rooms[room.code] = room
	g.room = room.code
	_send(p, "created", {"code": room.code, "expires_in": int(limits.waiting_ms)})
	log_line.emit("room opened (%d open)" % _rooms.size())


func _unused_code() -> String:
	var c := Protocol.new_code()
	while _rooms.has(c):
		c = Protocol.new_code()
	return c


func _join(p: Peer, msg: Dictionary, now_ms: int) -> void:
	var g := p.guest
	var ip_fails: Array[int] = _ip_join_fails.get(p.ip, [] as Array[int])
	if not _window_ok(p.join_fails, now_ms, 60000, int(limits.join_fails_per_conn)) \
			or not _window_ok(_global_join_fails, now_ms, 60000, int(limits.join_fails_global)) \
			or (not proxied and not _window_ok(ip_fails, now_ms, 60000, int(limits.join_fails_per_ip))):
		_error(p, "too_many_attempts")
		return
	var code := Protocol.normalize_code(msg.get("code"))
	var room: NetRoom = _rooms.get(code) if Protocol.valid_code(code) else null
	if room == null or room.state != "waiting" or room.seat_of(g.id) >= 0:
		p.join_fails.append(now_ms)
		_global_join_fails.append(now_ms)
		if not proxied:
			ip_fails.append(now_ms)
			_ip_join_fails[p.ip] = ip_fails
		_error(p, "own_game" if room and room.seat_of(g.id) >= 0 else "no_such_game")
		return
	var current: NetRoom = _rooms.get(g.room)
	if current and current.state == "playing":
		_error(p, "in_game")
		return
	_leave(g, now_ms)
	var seat := 0 if room.guests[0] == "" else 1
	room.guests[seat] = g.id
	room.names[seat] = g.name
	g.room = room.code
	room.start_game(_secret_seed())
	room.expires_ms = 0
	for s in 2:
		_send_seat(room, s, "start", _start_fields(room, s, false))
	log_line.emit("game started: %s" % room.mode)


static func _secret_seed() -> int:
	return Crypto.new().generate_random_bytes(4).decode_u32(0) & 0x7fffffff


func _cancel(p: Peer) -> void:
	var room: NetRoom = _rooms.get(p.guest.room)
	if room and room.state == "waiting":
		_rooms.erase(room.code)
		p.guest.room = ""
		_send(p, "closed", {"reason": "cancelled"})


func _command(p: Peer, msg: Dictionary, now_ms: int) -> void:
	var room: NetRoom = _rooms.get(p.guest.room)
	var seat := room.seat_of(p.guest.id) if room else -1
	if room == null or seat < 0 or room.state != "playing":
		_send(p, "rejected", {"error": "no_game"})
		return
	var cmd := Protocol.sanitize_command(msg.get("cmd"))
	if cmd.is_empty():
		_send(p, "rejected", {"error": "bad_command"})
		return
	if cmd.type == "offer_draw":
		if room.draw_offers[seat] >= int(limits.max_draw_offers):
			_send(p, "rejected", {"error": "too_many_draw_offers"})
			return
	var r := room.gm.submit(seat, cmd)
	if not r.get("ok", false):
		_send(p, "rejected", {"error": str(r.get("error", "illegal"))})
		return
	if cmd.type == "offer_draw":
		room.draw_offers[seat] += 1
	_flush(room, now_ms)


func _rematch(p: Peer, now_ms: int) -> void:
	var room: NetRoom = _rooms.get(p.guest.room)
	if room == null or room.state != "over":
		_error(p, "no_rematch")
		return
	var seat := room.seat_of(p.guest.id)
	var opp: Guest = _guests.get(room.guests[room.other(seat)])
	if opp == null or opp.room != room.code:
		_error(p, "opponent_left")
		return
	room.rematch[seat] = true
	if not room.rematch[room.other(seat)]:
		_send_seat(room, room.other(seat), "rematch_offered")
		return
	room.swap_seats()
	room.start_game(_secret_seed())
	room.expires_ms = 0
	for s in 2:
		_send_seat(room, s, "start", _start_fields(room, s, false))


## Resign if playing, then leave the room; the opponent is told.
func _leave(g: Guest, now_ms: int) -> void:
	var room: NetRoom = _rooms.get(g.room)
	g.room = ""
	if room == null:
		return
	var seat := room.seat_of(g.id)
	if seat < 0:
		return
	if room.state == "waiting":
		_rooms.erase(room.code)
		return
	if room.state == "playing":
		room.gm.submit(seat, {"type": "resign"})
		_flush(room, now_ms)
	_close_room(room, "opponent_left", g.id)


## Ends a room for good. Everyone but `except_id` is told why.
func _close_room(room: NetRoom, reason: String, except_id := "") -> void:
	_rooms.erase(room.code)
	for s in 2:
		var g: Guest = _guests.get(room.guests[s])
		if g and g.room == room.code:
			g.room = ""
			if g.id != except_id and g.peer:
				_send(g.peer, "closed", {"reason": reason})


# ---------------------------------------------------------------- rooms over time

func _tick_rooms(delta: int, now_ms: int) -> void:
	for room: NetRoom in _rooms.values():
		match room.state:
			"waiting":
				if now_ms > room.expires_ms:
					_close_room(room, "expired")
			"playing":
				room.tick(delta, now_ms, int(limits.first_move_ms))
				for s in 2:
					if room.state == "playing" and room.away_until[s] > 0 and now_ms > room.away_until[s]:
						room.gm.end_game(room.other(s), "abandoned")
				if not room.pending.is_empty():
					_flush(room, now_ms)
			"over":
				if now_ms > room.expires_ms:
					_close_room(room, "expired")


## Sends each present player their view and the events since the last flush.
func _flush(room: NetRoom, now_ms: int) -> void:
	if room.state == "over" and room.expires_ms == 0:
		room.expires_ms = now_ms + int(limits.over_ms)
		room.away_until = [0, 0]
	for s in 2:
		_send_seat(room, s, "update", {"view": room.view_for(s), "events": room.events_for(s)})
	room.pending.clear()


func _sweep(now_ms: int) -> void:
	for ip in _ip_join_fails.keys():
		var a: Array[int] = _ip_join_fails[ip]
		if a.is_empty() or now_ms - a.back() > 60000:
			_ip_join_fails.erase(ip)
	for ip in _ip_new_guests.keys():
		var a: Array[int] = _ip_new_guests[ip]
		if a.is_empty() or now_ms - a.back() > 3600 * 1000:
			_ip_new_guests.erase(ip)
	for id in _guests.keys():
		var g: Guest = _guests[id]
		if g.peer == null and g.room == "" and now_ms - g.last_ms > int(limits.guest_idle_ms):
			_guests.erase(id)
			_guests_by_hash.erase(g.token_hash)
