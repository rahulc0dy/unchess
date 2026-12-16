extends RefCounted
## Online play over real WebSockets: a MatchServer and clients in one process,
## talking over 127.0.0.1. Includes the abuse cases (junk, floods, guessing).

var srv: MatchServer
var clients: Array[NetClient] = []
var inbox := {}         # NetClient -> [messages]
var raws: Array[WebSocketPeer] = []
var raw_inbox := {}     # WebSocketPeer -> [messages]
const SECRET_HEX := "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"


func _setup() -> void:
	srv = MatchServer.new()
	srv.limits.grace_ms = 400
	var err := srv.listen(0, "127.0.0.1")
	assert(err == OK)
	clients.clear()
	inbox.clear()
	raws.clear()


func _teardown() -> void:
	for c in clients:
		c.close()
		c.forget_identity()
	srv.stop()


func _url() -> String:
	return "ws://127.0.0.1:%d" % srv.port()


func _client(label: String, token_file := "") -> NetClient:
	var c := NetClient.new()
	c.debug_build = true
	c.name = label
	c.token_path = "user://test_online_%s.cfg" % (token_file if token_file != "" else label)
	var box: Array = []
	inbox[c] = box
	c.message.connect(func(m): box.append(m))
	clients.append(c)
	c.open(_url(), Time.get_ticks_msec())
	return c


func _poll() -> void:
	var now := Time.get_ticks_msec()
	srv.poll(now)
	for c in clients:
		c.poll(now)
	for r in raws:
		r.poll()
		while raw_inbox.has(r) and r.get_available_packet_count() > 0:
			var m := Protocol.parse(r.get_packet().get_string_from_utf8(), Protocol.MAX_SERVER_MESSAGE_BYTES, Protocol.MAX_SERVER_DEPTH)
			if not m.is_empty():
				(raw_inbox.get_or_add(r, []) as Array).append(m)


## Polls until cond() is true (or the time runs out). Returns cond().
func _until(cond: Callable, ms := 3000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		_poll()
		if cond.call():
			return true
		OS.delay_msec(2)
	return cond.call()


func _last(c: NetClient, t: String) -> Dictionary:
	var box: Array = inbox[c]
	for i in range(box.size() - 1, -1, -1):
		if box[i].t == t:
			return box[i]
	return {}


func _count(c: NetClient, t: String) -> int:
	return (inbox[c] as Array).filter(func(m): return m.t == t).size()


## Two players in a game. A created it as White.
func _pair(mode := "standard", tc := "blitz_5_0") -> Array[NetClient]:
	var a := _client("Alice")
	var b := _client("Bob")
	_until(func(): return a.is_online() and b.is_online())
	a.create(mode, tc, "white")
	_until(func(): return not _last(a, "created").is_empty())
	b.join(str(_last(a, "created").code).to_lower())
	_until(func(): return not _last(a, "start").is_empty() and not _last(b, "start").is_empty())
	return [a, b]


func _raw() -> WebSocketPeer:
	var r := WebSocketPeer.new()
	r.connect_to_url(_url())
	raws.append(r)
	_until(func(): return r.get_ready_state() == WebSocketPeer.STATE_OPEN)
	return r


func _raw_last(r: WebSocketPeer, t: String) -> Dictionary:
	var box: Array = raw_inbox.get(r, [])
	for i in range(box.size() - 1, -1, -1):
		if box[i].t == t:
			return box[i]
	return {}


## Why the server refused a raw connection: its error message, or (when that
## arrived together with the close frame and was lost) the close reason.
func _refusal(r: WebSocketPeer) -> String:
	var code := str(_raw_last(r, "error").get("code", ""))
	if code == "" and _closed(r):
		code = r.get_close_reason()
	return code


func _ticket(uid: String, name: String, exp_in := 300) -> String:
	return load("res://tests/test_protocol.gd").sign_ticket(SECRET_HEX.hex_decode(), uid, name, int(Time.get_unix_time_from_system()) + exp_in)


## A raw connection that says hello with a ticket.
func _ticket_hello(ticket: String, name := "Typed name") -> WebSocketPeer:
	var r := _raw()
	raw_inbox[r] = []
	r.send_text(Protocol.encode("hello", {"v": Protocol.VERSION, "name": name, "ticket": ticket}))
	_until(func(): return not _raw_last(r, "welcome").is_empty() or not _raw_last(r, "error").is_empty() or _closed(r))
	return r


func _closed(r: WebSocketPeer) -> bool:
	return r.get_ready_state() == WebSocketPeer.STATE_CLOSED


# ---------------------------------------------------------------- happy paths

func test_friend_game_end_to_end(t) -> void:
	_setup()
	var ab := _pair()
	var a := ab[0]
	var b := ab[1]
	var sa := _last(a, "start")
	var sb := _last(b, "start")
	t.eq(int(sa.seat), 0, "creator chose White")
	t.eq(int(sb.seat), 1)
	t.eq(sa.names, ["Alice", "Bob"])
	t.eq(sa.view.legal.size(), 20, "White gets the 20 opening moves")
	t.eq(sb.view.legal.size(), 0, "Black waits")
	t.ok(not sa.rated, "friend games are unrated")
	a.command({"type": "move", "uci": "e2e4"})
	t.ok(_until(func(): return _count(b, "update") >= 1 and _count(a, "update") >= 1), "both told about the move")
	var ub := _last(b, "update")
	t.eq(ub.events[0].san, "e4")
	t.eq(ub.view.legal.size(), 20, "now Black has moves")
	var cfg := MatchConfig.new()
	var m := MirrorMatch.for_seat(cfg, 1)
	t.ok(m.apply(ub.view, ub.events), "the view drives a mirror")
	t.eq(m.current_seat(), 1)
	_teardown()


func test_moves_refused_out_of_turn_or_illegal(t) -> void:
	_setup()
	var ab := _pair()
	var a := ab[0]
	var b := ab[1]
	b.command({"type": "move", "uci": "e7e5"})
	t.ok(_until(func(): return not _last(b, "rejected").is_empty()), "Black can't move first")
	a.command({"type": "move", "uci": "e2e5"})
	a.command({"type": "teleport", "uci": "e2e4"})
	t.ok(_until(func(): return _count(a, "rejected") >= 2), "illegal and unknown commands refused")
	t.eq(_count(b, "update"), 0, "nothing changed for the opponent")
	a.command({"type": "resign", "seat": 1})          # tries to resign for Black
	t.ok(_until(func(): return _count(b, "update") >= 1))
	var over := _last(b, "update")
	t.eq(int(over.view.result.winner_seat), 1, "the seat comes from the connection: White resigned")
	_teardown()


func test_uno_secrets_never_reach_the_opponent(t) -> void:
	_setup()
	var ab := _pair("uno")
	var a := ab[0]
	var b := ab[1]
	a.command({"type": "move", "uci": "g1f3"})
	_until(func(): return _count(b, "update") >= 1)
	var room: NetRoom = srv._rooms.values()[0]
	var u: UnoMode = room.gm.mode
	var text := JSON.stringify(inbox[b])
	t.ok(not text.contains("\"hands\""), "no full hands")
	t.ok(not text.contains("\"deck\""), "no deck")
	t.ok(not text.contains("seed"), "no seed")
	t.eq(_last(b, "update").view.mode.hand.map(func(x): return int(x)), Array(u.hands[1]), "Bob sees his own hand")
	t.eq(int(_last(b, "update").view.mode.hand_counts[0]), u.hands[0].size(), "and only a count of Alice's")
	_teardown()


func test_reconnect_resumes_the_seat(t) -> void:
	_setup()
	var ab := _pair()
	var a := ab[0]
	var b := ab[1]
	a.close()
	t.ok(_until(func(): return not _last(b, "presence").is_empty()), "Bob is told Alice dropped")
	t.ok(not _last(b, "presence").online)
	var a2 := _client("Alice2", "Alice")       # same phone, same token
	t.ok(_until(func(): return not _last(a2, "start").is_empty()), "Alice gets her game back")
	t.eq(int(_last(a2, "start").seat), 0)
	t.ok(_last(a2, "start").resumed)
	t.ok(_until(func(): return _last(b, "presence").online), "Bob is told she is back")
	a2.command({"type": "move", "uci": "d2d4"})
	t.ok(_until(func(): return _count(b, "update") >= 1), "and she can play on")
	_teardown()


func test_leaving_for_good_loses_by_abandonment(t) -> void:
	_setup()
	var ab := _pair()
	ab[0].close()
	var b := ab[1]
	t.ok(_until(func(): return _count(b, "update") >= 1, 3000), "the server ends it after the grace period")
	var v: Dictionary = _last(b, "update").view
	t.eq(v.result.reason, "abandoned")
	t.eq(int(v.result.winner_seat), 1)
	_teardown()


func test_server_decides_timeouts(t) -> void:
	_setup()
	var ab := _pair("standard", "bullet_1_0")
	var room: NetRoom = srv._rooms.values()[0]
	room.gm.clock_ms[0] = 30
	_until(func(): return false, 150)
	t.ok(not room.gm.over, "clocks wait for both players' first moves")
	ab[0].command({"type": "move", "uci": "e2e4"})
	_until(func(): return _count(ab[1], "update") >= 1)
	t.ok(not _last(ab[1], "update").view.clock_running)
	ab[1].command({"type": "move", "uci": "e7e5"})
	_until(func(): return _count(ab[1], "update") >= 2)
	t.ok(_last(ab[1], "update").view.clock_running, "now they run")
	room.gm.clock_ms[0] = 30
	t.ok(_until(func(): return _last(ab[1], "update").view.over))
	t.eq(_last(ab[1], "update").view.result.reason, "timeout")
	_teardown()


func test_game_nobody_starts_is_aborted(t) -> void:
	_setup()
	srv.limits.first_move_ms = 200
	var ab := _pair()
	t.ok(_until(func(): return _count(ab[1], "update") >= 1))
	t.eq(_last(ab[1], "update").view.result.reason, "aborted")
	t.eq(int(_last(ab[1], "update").view.result.winner_seat), -1, "nobody wins")
	_teardown()


func test_rematch_swaps_colours(t) -> void:
	_setup()
	var ab := _pair()
	var a := ab[0]
	var b := ab[1]
	a.command({"type": "resign"})
	_until(func(): return _count(b, "update") >= 1)
	a.send("rematch")
	t.ok(_until(func(): return not _last(b, "rematch_offered").is_empty()), "Bob is asked")
	b.send("rematch")
	t.ok(_until(func(): return _count(a, "start") == 2 and _count(b, "start") == 2))
	t.eq(int(_last(a, "start").seat), 1, "Alice plays Black now")
	t.eq(int(_last(b, "start").seat), 0)
	_teardown()


func test_waiting_room_expires_and_cancel(t) -> void:
	_setup()
	srv.limits.waiting_ms = 150
	var a := _client("Alice")
	_until(func(): return a.is_online())
	a.create("dice", "rapid_10_0", "random")
	t.ok(_until(func(): return not _last(a, "closed").is_empty()), "unjoined codes expire")
	t.eq(_last(a, "closed").reason, "expired")
	t.eq(srv.room_count(), 0)
	srv.limits.waiting_ms = 60000
	a.create("dice", "rapid_10_0", "random")
	_until(func(): return srv.room_count() == 1)
	a.send("cancel")
	t.ok(_until(func(): return srv.room_count() == 0), "cancel closes the room")
	_teardown()


func test_release_build_refuses_plain_websocket(t) -> void:
	var c := NetClient.new()
	c.debug_build = false
	t.ok(not c.open("ws://127.0.0.1:8787", 0))
	t.eq(c.last_error, "insecure_url")


# ---------------------------------------------------------------- abuse

func test_anything_before_hello_is_dropped(t) -> void:
	_setup()
	var r := _raw()
	r.send_text(Protocol.encode("create", {"mode": "standard", "tc": "blitz_5_0", "color": "white"}))
	t.ok(_until(func(): return _closed(r)), "closed")
	t.eq(srv.room_count(), 0)
	_teardown()


func test_silent_connections_are_dropped(t) -> void:
	_setup()
	srv.limits.hello_ms = 150
	var r := _raw()
	t.ok(_until(func(): return _closed(r)), "no hello in time: closed")
	t.ok(_until(func(): return srv.peer_count() == 0), "and forgotten")
	_teardown()


func test_junk_oversize_and_binary_are_dropped(t) -> void:
	_setup()
	for payload in ["{nope", "[1,2,3]", "{\"t\":\"hello\",\"v\":1,\"name\":\"" + "x".repeat(5000) + "\"}", "{\"t\":" + "[".repeat(50) + "]".repeat(50) + "}"]:
		var r := _raw()
		r.send_text(payload)
		t.ok(_until(func(): return _closed(r)), "closed after: %s" % payload.left(30))
	var rb := _raw()
	rb.send("hi".to_utf8_buffer())
	t.ok(_until(func(): return _closed(rb)), "binary frames are refused")
	var rv := _raw()
	rv.send_text(Protocol.encode("hello", {"v": 999, "name": "x"}))
	t.ok(_until(func(): return _closed(rv)), "unknown protocol versions are refused")
	_teardown()


func test_floods_are_cut_off(t) -> void:
	_setup()
	var r := _raw()
	r.send_text(Protocol.encode("hello", {"v": Protocol.VERSION, "name": "x"}))
	for i in 120:
		r.send_text(Protocol.encode("ping"))
	t.ok(_until(func(): return _closed(r)), "a burst of 120 messages closes the connection")
	t.eq(r.get_close_code(), 1008)
	_teardown()


func test_code_guessing_is_locked_out(t) -> void:
	_setup()
	var a := _client("Alice")
	var m := _client("Mallory")
	_until(func(): return a.is_online() and m.is_online())
	a.create("standard", "blitz_5_0", "white")
	_until(func(): return not _last(a, "created").is_empty())
	var code: String = _last(a, "created").code
	for i in srv.limits.join_fails_per_conn:
		m.join("ZZZZZ" + str(2 + i))
	_until(func(): return _count(m, "error") >= int(srv.limits.join_fails_per_conn))
	m.join(code)
	t.ok(_until(func(): return _last(m, "error").code == "too_many_attempts"), "locked out even with the right code")
	t.eq(_count(m, "start"), 0)
	_teardown()


func test_draw_offers_are_limited(t) -> void:
	_setup()
	srv.limits.max_draw_offers = 1
	var ab := _pair()
	var a := ab[0]
	var b := ab[1]
	a.command({"type": "offer_draw"})
	_until(func(): return _count(b, "update") >= 1)
	b.command({"type": "decline_draw"})
	_until(func(): return _count(a, "update") >= 2)
	a.command({"type": "offer_draw"})
	t.ok(_until(func(): return _last(a, "rejected").get("error", "") == "too_many_draw_offers"))
	_teardown()


func test_third_player_and_own_code_are_refused(t) -> void:
	_setup()
	var a := _client("Alice")
	_until(func(): return a.is_online())
	a.create("standard", "blitz_5_0", "white")
	_until(func(): return not _last(a, "created").is_empty())
	var code: String = _last(a, "created").code
	a.join(code)
	t.ok(_until(func(): return _last(a, "error").get("code", "") == "own_game"), "you can't join your own game")
	var b := _client("Bob")
	_until(func(): return b.is_online())
	b.join(code)
	_until(func(): return _count(b, "start") == 1)
	var m := _client("Mallory")
	_until(func(): return m.is_online())
	m.join(code)
	t.ok(_until(func(): return _last(m, "error").get("code", "") == "no_such_game"), "a started game takes nobody else")
	m.command({"type": "resign"})
	t.ok(_until(func(): return _last(m, "rejected").get("error", "") == "no_game"), "and outsiders can't act on it")
	t.ok(not srv._rooms.values()[0].gm.over)
	_teardown()


func test_forged_token_gets_a_fresh_identity(t) -> void:
	_setup()
	var a := _client("Alice")
	_until(func(): return a.is_online())
	var cf := ConfigFile.new()
	cf.set_value("guest", "token", "ab".repeat(32))
	cf.save("user://test_online_Forger.cfg")
	var f := _client("Forger")
	_until(func(): return f.is_online())
	t.ok(f.guest_id != "" and f.guest_id != a.guest_id, "an unknown token is just a new guest")
	var saved := ConfigFile.new()
	saved.load("user://test_online_Forger.cfg")
	t.ok(saved.get_value("guest", "token") != "ab".repeat(32), "and the server issues a real one")
	_teardown()


func test_second_device_takes_over_the_seat(t) -> void:
	_setup()
	var ab := _pair()
	var a2 := _client("Alice-tablet", "Alice")
	t.ok(_until(func(): return not _last(a2, "start").is_empty()), "the new device gets the game")
	t.ok(_until(func(): return ab[0].last_error == "replaced" or _last(ab[0], "error").get("code", "") == "replaced"), "the old one is told")
	t.ok(_until(func(): return ab[0].status == "offline"), "and stops reconnecting")
	_teardown()


func test_fog_hides_moves_on_the_wire(t) -> void:
	_setup()
	var ab := _pair("uno")
	var a := ab[0]
	var b := ab[1]
	var room: NetRoom = srv._rooms.values()[0]
	(room.gm.mode as UnoMode).fog_on[1] = true       # as if Alice had just played Fog of War
	a.command({"type": "move", "uci": "b1c3"})
	_until(func(): return _count(b, "update") >= 1 and _count(a, "update") >= 1)
	var ub := _last(b, "update")
	var mv: Array = ub.events.filter(func(e): return e.type == "moved")
	t.eq(mv[0].san, "?", "Bob doesn't learn the move")
	t.eq(mv[0].uci, "")
	t.ok(not JSON.stringify(ub).contains("c3"), "not even the square")
	var seen := Board.from_fen(ub.view.fen)
	t.eq(seen.squares.count(Piece.make(Piece.KNIGHT, Piece.WHITE)), 0, "nor Alice's pieces")
	t.eq(_last(a, "update").events.filter(func(e): return e.type == "moved")[0].san, "Nc3", "Alice sees her own move")
	_teardown()


func test_connection_caps(t) -> void:
	_setup()
	srv.limits.max_per_ip = 3
	var rs: Array[WebSocketPeer] = []
	for i in 4:
		var r := WebSocketPeer.new()
		r.connect_to_url(_url())
		raws.append(r)
		rs.append(r)
	_until(func(): return _closed(rs[3]) and rs[2].get_ready_state() == WebSocketPeer.STATE_OPEN)
	t.eq(srv.peer_count(), 3, "one address gets at most max_per_ip connections")
	t.ok(_closed(rs[3]))
	srv.proxied = true
	var r5 := _raw()
	t.eq(r5.get_ready_state(), WebSocketPeer.STATE_OPEN, "behind a proxy, addresses are not counted")
	_teardown()


func test_tls_is_terminated_by_the_server(t) -> void:
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	var cert := crypto.generate_self_signed_certificate(key, "CN=localhost,O=Uncastle Test,C=US")
	srv = MatchServer.new()
	srv.listen(0, "127.0.0.1", TLSOptions.server(key, cert))
	clients.clear()
	inbox.clear()
	raws.clear()
	var r := WebSocketPeer.new()
	r.connect_to_url("wss://127.0.0.1:%d" % srv.port(), TLSOptions.client_unsafe())
	raws.append(r)
	t.ok(_until(func(): return r.get_ready_state() == WebSocketPeer.STATE_OPEN, 5000), "wss handshake completes")
	r.send_text(Protocol.encode("hello", {"v": Protocol.VERSION, "name": "tls"}))
	var got := []
	t.ok(_until(func():
		while r.get_available_packet_count() > 0:
			got.append(Protocol.parse(r.get_packet().get_string_from_utf8(), Protocol.MAX_SERVER_MESSAGE_BYTES, Protocol.MAX_SERVER_DEPTH))
		return not got.is_empty()), "and the server answers over TLS")
	t.eq(got[0].get("t", ""), "welcome")
	_teardown()


# ---------------------------------------------------------------- account tickets

func test_ticket_hello_uses_account_identity(t) -> void:
	_setup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var r := _ticket_hello(_ticket("42", "Rahul_1"), "Someone Else")
	var w := _raw_last(r, "welcome")
	t.eq(w.get("id"), "u:42", "the account is the identity")
	t.ok(Protocol.valid_token(w.get("token")), "with a resume token")
	r.send_text(Protocol.encode("create", {"mode": "standard", "tc": "blitz_5_0", "color": "white"}))
	_until(func(): return not _raw_last(r, "created").is_empty())
	var b := _client("Bob")
	b.join(str(_raw_last(r, "created").code))
	t.ok(_until(func(): return not _last(b, "start").is_empty()), "a friend joins")
	t.eq(_last(b, "start").names, ["Rahul_1", "Bob"], "the opponent sees the account name, not the typed one")
	_teardown()


func test_bad_ticket_closes(t) -> void:
	_setup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	for tk in [_ticket("42", "Rahul_1", -5), _ticket("42", "Rahul_1").replace(".", ".x"), "nonsense"]:
		var r := _ticket_hello(tk)
		t.ok(_until(func(): return _closed(r)), "the connection is closed")
		t.eq(_refusal(r), "bad_ticket", "refused: %s" % tk.left(12))
		t.ok(_raw_last(r, "welcome").is_empty(), "no identity handed out")
	_teardown()


func test_tickets_refused_without_secret(t) -> void:
	_setup()
	var r := _ticket_hello(_ticket("42", "Rahul_1"))
	_until(func(): return _closed(r))
	t.eq(_refusal(r), "bad_ticket", "a server with no secret trusts no ticket")
	_teardown()


## The account plays, drops, and comes back with only the resume token: no Go needed.
func _account_in_game() -> Array:
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var r := _ticket_hello(_ticket("42", "Rahul_1"))
	var token := str(_raw_last(r, "welcome").token)
	r.send_text(Protocol.encode("create", {"mode": "standard", "tc": "blitz_5_0", "color": "white"}))
	_until(func(): return not _raw_last(r, "created").is_empty())
	var b := _client("Bob")
	b.join(str(_raw_last(r, "created").code))
	_until(func(): return not _last(b, "start").is_empty() and not _raw_last(r, "start").is_empty())
	return [r, token, b]


func _token_file(label: String, token: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("guest", "token", token)
	cf.save("user://test_online_%s.cfg" % label)


func test_account_resumes_with_token_only(t) -> void:
	_setup()
	var got := _account_in_game()
	var r: WebSocketPeer = got[0]
	r.close()
	_until(func(): return _closed(r))
	_token_file("Rahul", got[1])
	var back := _client("Rahul")
	t.ok(_until(func(): return not _last(back, "start").is_empty()), "the account gets its game back")
	t.eq(int(_last(back, "start").seat), 0, "same seat")
	t.ok(_last(back, "start").resumed)
	t.eq(back.guest_id, "u:42")
	_teardown()


func test_new_ticket_rotates_token(t) -> void:
	_setup()
	var got := _account_in_game()
	var r2 := _ticket_hello(_ticket("42", "Rahul_1"))
	t.ok(str(_raw_last(r2, "welcome").get("token", "")) != got[1], "a new ticket hello issues a new token")
	_token_file("Stale", got[1])
	var stale := _client("Stale")
	_until(func(): return stale.is_online())
	t.ok(stale.guest_id != "u:42", "the old token no longer opens the account")
	_teardown()


func test_account_second_device_replaces(t) -> void:
	_setup()
	var got := _account_in_game()
	var r: WebSocketPeer = got[0]
	var r2 := _ticket_hello(_ticket("42", "Rahul_1"))
	t.ok(_until(func(): return not _raw_last(r2, "start").is_empty()), "the second phone gets the game")
	t.ok(_until(func(): return _refusal(r) == "replaced"), "the first is told")
	_teardown()


func test_client_sends_ticket_once(t) -> void:
	_setup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var c := NetClient.new()
	c.debug_build = true
	c.token_path = "user://test_online_ticketed.cfg"
	c.ticket = _ticket("42", "Rahul_1")
	inbox[c] = []
	clients.append(c)
	c.open(_url(), Time.get_ticks_msec())
	t.ok(_until(func(): return c.is_online()), "signed-in client connects")
	t.eq(c.guest_id, "u:42", "as the account")
	t.eq(c.ticket, "", "the ticket is used once")
	c.close()
	c.open(_url(), Time.get_ticks_msec())
	t.ok(_until(func(): return c.is_online()), "reconnects")
	t.eq(c.guest_id, "u:42", "with the resume token alone")
	_teardown()


func test_client_falls_back_to_guest_on_bad_ticket(t) -> void:
	_setup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var c := NetClient.new()
	c.debug_build = true
	c.token_path = "user://test_online_badticket.cfg"
	c.ticket = _ticket("42", "Rahul_1", -10)
	var refused := [false]
	c.ticket_refused.connect(func(): refused[0] = true)
	inbox[c] = []
	clients.append(c)
	c.open(_url(), Time.get_ticks_msec())
	t.ok(_until(func(): return refused[0]), "the client is told its ticket was refused")
	t.eq(c.last_error, "bad_ticket")
	t.ok(_until(func(): return c.status == "offline"), "and doesn't retry the same ticket")
	t.eq(c.ticket, "")
	_teardown()
