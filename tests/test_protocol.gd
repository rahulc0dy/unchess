extends RefCounted
## Online protocol: what each player is allowed to see, and what the server
## accepts. No sockets here (see test_net.gd for the real connection tests).


static func _uno() -> GameMatch:
	var cfg := MatchConfig.new()
	cfg.mode = "uno"
	cfg.seed = 12345
	cfg.players = [{"kind": "human", "name": "A", "difficulty": 1}, {"kind": "remote", "name": "B", "difficulty": 1}]
	var gm := GameMatch.create(cfg)
	gm.start()
	return gm


func test_view_keeps_secrets(t) -> void:
	var gm := _uno()
	var u: UnoMode = gm.mode
	var v := Protocol.view_for(gm, 0, [])
	var text := JSON.stringify(v)
	t.ok(not text.contains("seed"), "the seed is never sent")
	t.ok(not text.contains("12345"), "the seed value is never sent")
	t.ok(not v.mode.has("hands"), "no full hands")
	t.ok(not v.mode.has("deck"), "no deck order")
	t.eq(v.mode.hand, Array(u.hands[0]), "own hand is sent")
	t.eq(v.mode.hand_counts, [u.hands[0].size(), u.hands[1].size()], "only counts for both hands")
	t.eq(int(v.mode.deck_size), u.deck.size())
	var v1 := Protocol.view_for(gm, 1, [])
	t.eq(v1.mode.hand, Array(u.hands[1]), "the other seat gets its own hand")
	t.eq(v.legal.size(), gm.legal_moves().size(), "the player to move gets their legal moves")
	t.eq(v1.legal.size(), 0, "the waiting player gets none")


func test_view_under_fog_hides_opponent_pieces_and_moves(t) -> void:
	var gm := _uno()
	var u: UnoMode = gm.mode
	gm.submit(0, {"type": "move", "uci": "e2e4"})
	u.fog_on[1] = true                   # seat 1 is fogged (as after a Fog of War card)
	var hidden_for := [1]                # move 0 was made while seat 1 was fogged
	var v1 := Protocol.view_for(gm, 1, hidden_for)
	var b := Board.from_fen(v1.fen)
	var white_seen := 0
	for sq in 64:
		if b.squares[sq] != 0 and Piece.color_of(b.squares[sq]) == Piece.WHITE:
			white_seen += 1
	t.eq(white_seen, 0, "fogged player sees none of the opponent's pieces")
	t.eq(v1.moves[0].san, "?", "the move made under fog is hidden")
	t.eq(v1.moves[0].uci, "", "and so is its square")
	t.eq(v1.last, "", "no last-move highlight gives it away")
	var v0 := Protocol.view_for(gm, 0, hidden_for)
	t.eq(v0.moves[0].san, "e4", "the mover still sees their own move")
	u.fog_on[1] = false
	var after := Protocol.view_for(gm, 1, hidden_for)
	t.eq(after.moves[0].san, "e4", "revealed once the fog lifts")


func test_events_are_filtered_per_player(t) -> void:
	var drawn := {"type": "card_drawn", "seat": 0, "card": Cards.PLUS4}
	t.eq(Protocol.filter_event(drawn, 0, -1).get("card", -1), Cards.PLUS4, "you see your own card")
	t.ok(not Protocol.filter_event(drawn, 1, -1).has("card"), "the opponent does not")
	var moved := {"type": "moved", "seat": 0, "uci": "e2e4", "san": "e4", "capture": 0, "piece": Piece.make(Piece.PAWN, Piece.WHITE)}
	var hid := Protocol.filter_event(moved, 1, 1)
	t.eq(hid.uci, "", "a move hidden by fog has no squares")
	t.eq(hid.san, "?")
	t.eq(int(hid.piece), 0)
	t.eq(Protocol.filter_event(moved, 0, 1).uci, "e2e4", "the mover gets it in full")
	t.eq(Protocol.filter_event(moved, 1, -1).uci, "e2e4", "unhidden moves pass through")


func test_command_whitelist(t) -> void:
	t.eq(Protocol.sanitize_command({"type": "move", "uci": "e7e8q", "seat": 1}), {"type": "move", "uci": "e7e8q"}, "a valid move keeps only its fields")
	for bad in [
		{"type": "move", "uci": "e2e9"}, {"type": "move", "uci": 42}, {"type": "move"}, {"type": "move", "uci": "e2e4e5"},
		{"type": "play_card", "index": 1e9}, {"type": "play_card", "index": "3"}, {"type": "play_card", "index": 2.5},
		{"type": "play_card", "index": -1}, {"type": "play_card", "index": 1, "piece_type": 9},
		{"type": "play_card", "index": 1, "square": "z9"}, {"type": "play_card", "index": 1, "promo": "k"},
		{"type": "discard", "index": null}, {"type": "end_game"}, {"type": 7}, {}, [], "move", null,
	]:
		t.eq(Protocol.sanitize_command(bad), {}, "rejected: %s" % JSON.stringify(bad))
	t.eq(Protocol.sanitize_command({"type": "play_card", "index": 3.0, "piece_type": 5.0}), {"type": "play_card", "index": 3, "piece_type": 5})
	t.eq(Protocol.sanitize_command({"type": "play_card", "index": 0, "square": "e2", "promo": "n"}), {"type": "play_card", "index": 0, "square": "e2", "promo": "n"})
	t.eq(Protocol.sanitize_command({"type": "resign", "winner": 0}), {"type": "resign"})


func test_names_are_cleaned(t) -> void:
	t.eq(Protocol.sanitize_name("  Magnus  "), "Magnus")
	var nasty := "a" + String.chr(1) + String.chr(0x7F) + "b\nc" + String.chr(0x202E) + "d" + String.chr(0x200B) + "e"
	t.eq(Protocol.sanitize_name(nasty), "abcde", "control, bidi and zero-width characters go")
	t.eq(Protocol.sanitize_name("x".repeat(80)).length(), Protocol.NAME_MAX, "capped length")
	t.eq(Protocol.sanitize_name("   "), "Guest")
	t.eq(Protocol.sanitize_name(12), "Guest")
	t.eq(Protocol.sanitize_name("two   spaces"), "two spaces")


func test_parse_is_strict_and_quiet(t) -> void:
	t.eq(Protocol.parse("not json"), {})
	t.eq(Protocol.parse("[1,2]"), {})
	t.eq(Protocol.parse("{\"x\":1}"), {}, "needs a message type")
	t.eq(Protocol.parse("{\"t\":5}"), {}, "type must be text")
	t.eq(Protocol.parse("[".repeat(3000) + "]".repeat(3000)), {}, "deep nesting is refused before parsing")
	t.eq(Protocol.parse("{\"t\":\"x\",\"a\":" + "[".repeat(20) + "]".repeat(20) + "}"), {}, "too deep inside a message")
	t.eq(Protocol.parse("{\"t\":\"hello\",\"s\":\"[[[[[[[[[[[[[[\"}").get("t", ""), "hello", "brackets inside strings don't count")
	t.eq(Protocol.parse("{\"t\":\"" + "a".repeat(Protocol.MAX_MESSAGE_BYTES) + "\"}"), {}, "oversized text is refused")


func test_codes_and_tokens(t) -> void:
	var seen := {}
	for i in 300:
		var c := Protocol.new_code()
		t.ok(Protocol.valid_code(c), "generated code is valid: " + c)
		seen[c] = true
	t.ok(seen.size() > 295, "codes don't repeat in practice")
	t.eq(Protocol.normalize_code(" abc234 "), "ABC234")
	for bad in ["", "ABC23", "ABC2345", "ABCDE0", "ABCDEI", "ABCDEO", "ABCDE1", "ABC-23", 123456]:
		t.ok(not Protocol.valid_code(bad), "invalid code refused: %s" % str(bad))
	var tok := Protocol.new_token()
	t.eq(tok.length(), 64)
	t.ok(Protocol.valid_token(tok))
	t.ok(not Protocol.valid_token("zz" + tok.substr(2)))
	t.ok(tok != Protocol.new_token(), "tokens are random")
	t.eq(Protocol.hash_token(tok), Protocol.hash_token(tok), "hash is stable")
	t.ok(Protocol.hash_token(tok) != tok, "the stored form is not the token")


func test_url_policy(t) -> void:
	t.ok(Protocol.url_allowed("wss://chess.example.com", false), "TLS is fine in release")
	t.ok(not Protocol.url_allowed("ws://chess.example.com", false), "plain ws refused in release")
	t.ok(not Protocol.url_allowed("ws://127.0.0.1:8787", false), "even to localhost in release")
	t.ok(Protocol.url_allowed("ws://127.0.0.1:8787", true), "localhost in debug")
	t.ok(Protocol.url_allowed("ws://192.168.1.20:8787", true), "LAN in debug")
	t.ok(Protocol.url_allowed("ws://10.0.2.2:8787", true), "emulator host in debug")
	t.ok(not Protocol.url_allowed("ws://chess.example.com", true), "public host needs TLS even in debug")
	t.ok(not Protocol.url_allowed("ws://192.168.1.20.evil.com", true), "lookalike host refused")
	t.ok(not Protocol.url_allowed("http://chess.example.com", true))
	t.ok(not Protocol.url_allowed("", true))


# ---------------------------------------------------------------- mirror

static func _mirror_for(gm: GameMatch, seat: int) -> MirrorMatch:
	var cfg := MatchConfig.new()
	cfg.mode = gm.config.mode
	cfg.time_control = gm.config.time_control
	cfg.rated = false
	cfg.players = [{"kind": "human" if seat == 0 else "remote", "name": "A"}, {"kind": "human" if seat == 1 else "remote", "name": "B"}]
	var m := MirrorMatch.for_seat(cfg, seat)
	# views travel as JSON, so numbers come back as floats: test that path
	m.apply(JSON.parse_string(JSON.stringify(Protocol.view_for(gm, seat, []))), [])
	return m


func test_mirror_answers_like_the_real_match(t) -> void:
	var gm := _uno()
	gm.submit(0, {"type": "move", "uci": "d2d4"})
	for seat in 2:
		var m := _mirror_for(gm, seat)
		t.eq(m.current_seat(), gm.current_seat(), "seat %d: whose turn" % seat)
		t.eq(m.awaiting(), gm.awaiting(), "seat %d: awaiting" % seat)
		t.eq(m.board.to_fen(), gm.board.to_fen(), "seat %d: board" % seat)
		t.eq(m.color_for_seat(seat), gm.color_for_seat(seat))
		t.eq(m.move_log.size(), 1)
		t.eq(m.move_log[0].san, "d4")
		var u: UnoMode = gm.mode
		var mu: UnoMode = m.mode
		t.eq(Array(mu.hands[seat]), Array(u.hands[seat]), "seat %d: own hand" % seat)
		t.eq(mu.hands[1 - seat].size(), u.hands[1 - seat].size(), "seat %d: opponent hand size only" % seat)
		t.ok(mu.hands[1 - seat].all(func(c): return c == -1), "seat %d: opponent cards are blanks" % seat)
		t.eq(mu.deck.size(), u.deck.size())
		var mine := m.legal_moves().map(func(x): return Move.to_uci(x))
		var real := gm.legal_moves().map(func(x): return Move.to_uci(x)) if gm.current_seat() == seat else []
		mine.sort()
		real.sort()
		t.eq(mine, real, "seat %d: legal moves" % seat)


func test_mirror_dice_fields(t) -> void:
	var cfg := MatchConfig.new()
	cfg.mode = "dice"
	cfg.seed = 4
	var gm := GameMatch.create(cfg)
	gm.start()
	var m := _mirror_for(gm, 0)
	var d: DiceMode = gm.mode
	var md: DiceMode = m.mode
	t.eq([md.die1, md.die2, md.moves_left, md.piece_type, md.free], [d.die1, d.die2, d.moves_left, d.piece_type, d.free])


func test_mirror_sends_instead_of_playing(t) -> void:
	var gm := _uno()
	var m := _mirror_for(gm, 0)
	var sent: Array = []
	m.sender = func(cmd): sent.append(cmd)
	var fen := m.board.to_fen()
	var r := m.submit(0, {"type": "move", "uci": "e2e4"})
	t.ok(r.ok, "accepted for sending")
	t.eq(sent, [{"type": "move", "uci": "e2e4"}])
	t.eq(m.board.to_fen(), fen, "nothing changes until the server answers")
	var seen: Array = []
	m.event.connect(func(ev): seen.append(ev.type))
	t.eq(m.legal_moves().size(), 0, "no second move while one is in flight")
	t.ok(not m.submit(0, {"type": "move", "uci": "d2d4"}).ok)
	t.eq(sent.size(), 1)
	m.reject("illegal")
	t.eq(seen, ["rejected"], "a refusal arrives as an event")
	t.eq(m.legal_moves().size(), 20, "and the moves come back")


func test_mirror_clock_never_ends_the_game(t) -> void:
	var cfg := MatchConfig.new()
	cfg.time_control = "bullet_1_0"
	var gm := GameMatch.create(cfg)
	gm.start()
	var waiting := _mirror_for(gm, 1)
	waiting.tick(5000)
	t.eq(waiting.clock_ms[0], 60000, "online clocks wait for both first moves")
	gm.submit(0, {"type": "move", "uci": "e2e4"})
	gm.submit(1, {"type": "move", "uci": "e7e5"})
	var m := _mirror_for(gm, 1)
	m.tick(10 * 60 * 1000)
	t.eq(m.clock_ms[0], 0, "display clock runs down")
	t.ok(not m.over, "only the server ends a game")


func test_mirror_rejects_a_broken_view(t) -> void:
	var gm := _uno()
	var m := _mirror_for(gm, 0)
	var fen := m.board.to_fen()
	for bad in [{}, {"fen": 5}, {"fen": "x/y/z"}, {"fen": fen, "moves": "nope"}, {"fen": fen, "turn_seat": 7}]:
		t.ok(not m.apply(bad, []), "refused: %s" % JSON.stringify(bad))
	t.eq(m.board.to_fen(), fen, "state unchanged by broken views")


# ---------------------------------------------------------------- account tickets

const GOLDEN := "res://api/internal/ticket/testdata/golden.json"


static func _secret() -> PackedByteArray:
	var s := PackedByteArray()
	for i in 32:
		s.append(i + 1)
	return s


static func _b64url(b: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(b).replace("+", "-").replace("/", "_").replace("=", "")


## Signs a ticket the way the Go service does (api/internal/ticket).
static func sign_ticket(secret: PackedByteArray, uid: String, name: String, exp: int) -> String:
	var p := _b64url(('{"uid":%s,"name":%s,"exp":%d}' % [JSON.stringify(uid), JSON.stringify(name), exp]).to_utf8_buffer())
	return p + "." + _b64url(Crypto.new().hmac_digest(HashingContext.HASH_SHA256, secret, p.to_utf8_buffer()))


func test_ticket_golden_matches_go(t) -> void:
	var g: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN))
	t.ok(g != null and g.has("ticket"), "the Go service's sample ticket is readable")
	var who := Protocol.verify_ticket(g.ticket, str(g.secret_hex).hex_decode(), int(g.exp) - 10)
	t.eq(who, {"uid": "42", "name": "Rahul_1"}, "the game server reads the Go ticket")
	t.eq(sign_ticket(_secret(), "42", "Rahul_1", 1800000000), g.ticket, "and signs identically")


func test_ticket_expired(t) -> void:
	var tk := sign_ticket(_secret(), "42", "Rahul_1", 1000)
	t.eq(Protocol.verify_ticket(tk, _secret(), 999).get("uid", ""), "42")
	t.eq(Protocol.verify_ticket(tk, _secret(), 1000), {}, "not valid at its expiry second")


func test_ticket_tampered(t) -> void:
	var tk := sign_ticket(_secret(), "42", "Rahul_1", 1000)
	var forged := sign_ticket(_secret(), "43", "Rahul_1", 1000).get_slice(".", 0) + "." + tk.get_slice(".", 1)
	t.eq(Protocol.verify_ticket(forged, _secret(), 1), {}, "another payload with this signature")
	var other := _secret()
	other[0] = 9
	t.eq(Protocol.verify_ticket(tk, other, 1), {}, "another secret")
	t.eq(Protocol.verify_ticket(tk, PackedByteArray(), 1), {}, "no secret: nothing is trusted")
	for junk in ["", ".", "a.b.c", "!!!.???", tk + ".x", 42, null]:
		t.eq(Protocol.verify_ticket(junk, _secret(), 1), {}, "junk %s" % str(junk))


func test_ticket_bad_name_rejected(t) -> void:
	for n in ["Ra hul", "ab", "x".repeat(21), "Rahul" + String.chr(0x202e)]:
		t.eq(Protocol.verify_ticket(sign_ticket(_secret(), "42", n, 1000), _secret(), 1), {}, "name %s" % n)
	t.eq(Protocol.verify_ticket(sign_ticket(_secret(), "4x2", "Rahul_1", 1000), _secret(), 1), {}, "uid must be digits")


func test_ticket_too_long(t) -> void:
	var tk := sign_ticket(_secret(), "1".repeat(400), "Rahul_1", 1000)
	t.ok(tk.length() > 512)
	t.eq(Protocol.verify_ticket(tk, _secret(), 1), {}, "over 512 characters")
