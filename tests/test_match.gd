extends RefCounted


static func make_match(mode := "standard", tc := "blitz_5_0", fen := "", seed := 7) -> GameMatch:
	var cfg := MatchConfig.new()
	cfg.mode = mode
	cfg.time_control = tc
	cfg.seed = seed
	cfg.start_fen = fen
	cfg.players = [{"kind": "human", "name": "A", "difficulty": 1}, {"kind": "human", "name": "B", "difficulty": 1}]
	var gm := GameMatch.create(cfg)
	return gm


static func play(gm: GameMatch, ucis: Array) -> void:
	for u in ucis:
		var r := gm.submit(gm.current_seat(), {"type": "move", "uci": u})
		assert(r.ok, "move %s failed: %s" % [u, r.error])


func test_rng_determinism(t) -> void:
	var a := SeededRng.new(42)
	var b := SeededRng.new(42)
	for i in 5:
		t.eq(a.next_u32(), b.next_u32())
	t.eq(SeededRng.new(1).next_u32(), 270369)


func test_rejects_wrong_seat(t) -> void:
	var gm := make_match()
	gm.start()
	var r := gm.submit(1, {"type": "move", "uci": "e7e5"})
	t.ok(not r.ok)
	t.eq(r.error, "not_your_turn")
	t.ok(not gm.submit(0, {"type": "move", "uci": "e2e5"}).ok, "illegal rejected")


func test_fools_mate_result(t) -> void:
	var gm := make_match()
	var overs := [0]
	gm.event.connect(func(ev): if ev.type == "game_over": overs[0] += 1)
	gm.start()
	play(gm, ["f2f3", "e7e5", "g2g4", "d8h4"])
	t.ok(gm.over)
	t.eq(gm.result, {"winner_seat": 1, "reason": "checkmate"})
	t.eq(overs[0], 1)
	t.eq(gm.move_log[-1].san, "Qh4#")
	t.eq(gm.stats.seats[1].mate_piece, Piece.QUEEN)
	t.eq(gm.awaiting(), "none")


func test_underpromotion(t) -> void:
	var gm := make_match("standard", "blitz_5_0", "8/4P3/8/8/8/8/k7/4K3 w - - 0 1")
	gm.start()
	t.ok(gm.submit(0, {"type": "move", "uci": "e7e8n"}).ok)
	t.eq(gm.board.squares[Move.sq_from_name("e8")], Piece.make(Piece.KNIGHT, Piece.WHITE))
	t.eq(gm.stats.seats[0].promotions, 1)
	t.eq(gm.stats.seats[0].promoted_queen, 0)


func test_clock_and_increment(t) -> void:
	var gm := make_match("standard", "bullet_2_1")
	gm.start()
	gm.tick(5000)
	play(gm, ["e2e4"])
	t.eq(gm.clock_ms[0], 116000)
	t.eq(gm.clock_ms[1], 120000)


func test_timeout_loss(t) -> void:
	var gm := make_match("standard", "bullet_1_0")
	gm.start()
	gm.tick(61000)
	t.ok(gm.over)
	t.eq(gm.result, {"winner_seat": 1, "reason": "timeout"})
	t.eq(gm.clock_ms[0], 0)


func test_timeout_vs_bare_king_is_draw(t) -> void:
	var gm := make_match("standard", "bullet_1_0", "4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
	gm.start()
	gm.tick(61000)
	t.eq(gm.result, {"winner_seat": -1, "reason": "timeout"})


func test_stats_capture_castle(t) -> void:
	var gm := make_match()
	gm.start()
	play(gm, ["e2e4", "d7d5", "e4d5", "g8f6", "g1f3", "f6d5", "f1c4", "a7a6", "e1g1"])
	t.eq(gm.stats.seats[0].captures, 1)
	t.eq(gm.stats.seats[0].pawn_captures, 1)
	t.eq(gm.stats.seats[1].captures, 1)
	t.eq(gm.stats.seats[1].pieces_lost, 1)
	t.ok(gm.stats.seats[0].castled)
	t.eq(gm.stats.seats[0].moves, 5)


func test_resign_and_draw_agreement(t) -> void:
	var gm := make_match()
	gm.start()
	t.ok(gm.submit(1, {"type": "resign"}).ok)
	t.eq(gm.result, {"winner_seat": 0, "reason": "resign"})
	gm = make_match()
	gm.start()
	t.ok(gm.submit(0, {"type": "offer_draw"}).ok)
	t.ok(not gm.submit(0, {"type": "accept_draw"}).ok, "cannot accept own offer")
	t.ok(gm.submit(1, {"type": "accept_draw"}).ok)
	t.eq(gm.result, {"winner_seat": -1, "reason": "agreement"})


func test_snapshot_is_plain_data(t) -> void:
	var gm := make_match()
	gm.start()
	play(gm, ["e2e4"])
	var snap := gm.snapshot()
	var back = JSON.parse_string(JSON.stringify(snap))
	t.ok(back is Dictionary, "json roundtrip")
	t.eq(back.fen, gm.board.to_fen())
	t.eq(int(back.turn_seat), 1)


func test_untimed_game_never_times_out(t) -> void:
	var gm := make_match("standard", "untimed")
	gm.start()
	t.ok(not gm.timed, "untimed match reports no clock")
	gm.tick(10 * 3600 * 1000)
	t.ok(not gm.over, "ten hours on move does not end the game")
	play(gm, ["e2e4", "e7e5"])
	t.ok(not gm.over and gm.move_log.size() == 2, "moves still play normally")
	t.eq(TimeControls.ALL["untimed"].label, "No clock")


func test_untimed_uno_deck_has_no_time_steal(t) -> void:
	var gm := make_match("uno", "untimed")
	gm.start()
	var u: UnoMode = gm.mode
	var all: Array = u.deck.duplicate() + u.hands[0] + u.hands[1]
	t.ok(not all.has(Cards.TIME_STEAL), "Time Steal is left out when there is no clock")
	var timed := make_match("uno", "blitz_5_0")
	timed.start()
	var tu: UnoMode = timed.mode
	t.ok((tu.deck.duplicate() + tu.hands[0] + tu.hands[1]).has(Cards.TIME_STEAL), "timed games keep Time Steal")
	# reshuffles of an empty deck must not bring it back either
	u.deck.clear()
	u.discard_pile.clear()
	u.hands[0].clear()
	for i in 30:
		u._draw(gm, 0, false)
	t.ok(not u.hands[0].has(Cards.TIME_STEAL), "a rebuilt deck has no Time Steal")
