extends RefCounted

const TM := preload("res://tests/test_match.gd")


func _uno(fen := "", seed := 7) -> GameMatch:
	return TM.make_match("uno", "blitz_5_0", fen, seed)


func _mv(gm: GameMatch, uci: String) -> Dictionary:
	return gm.submit(gm.current_seat(), {"type": "move", "uci": uci})


func _card(gm: GameMatch, card: int, extra := {}) -> Dictionary:
	var seat := gm.current_seat()
	gm.mode.hands[seat] = [card]
	var cmd := {"type": "play_card", "index": 0}
	cmd.merge(extra)
	return gm.submit(seat, cmd)


func test_deal_and_draw(t) -> void:
	var gm := _uno()
	gm.start()
	t.eq(gm.mode.hands[0].size(), 5)
	t.eq(gm.mode.hands[1].size(), 5)
	t.ok(_mv(gm, "e2e4").ok)
	t.eq(gm.mode.hands[0].size(), 6)
	t.eq(gm.mode.deck.size(), 89)


func test_discard_at_seven(t) -> void:
	var gm := _uno()
	gm.start()
	gm.mode.hands[0] = [0, 1, 4, 4, 4, 4, 4]
	t.ok(_mv(gm, "e2e4").ok)
	t.eq(gm.awaiting(), "discard")
	t.eq(gm.current_seat(), 0)
	t.ok(not gm.submit(1, {"type": "move", "uci": "e7e5"}).ok, "opponent waits")
	t.ok(gm.submit(0, {"type": "discard", "index": 0}).ok)
	t.eq(gm.mode.hands[0].size(), 7)
	t.eq(gm.current_seat(), 1)
	t.eq(gm.stats.seats[0].max_hand, 7)


func test_one_card_per_turn(t) -> void:
	var gm := _uno()
	gm.start()
	gm.mode.hands[0] = [Cards.SHIELD, Cards.SHIELD]
	t.ok(gm.submit(0, {"type": "play_card", "index": 0}).ok)
	t.eq(gm.submit(0, {"type": "play_card", "index": 0}).error, "card_already_played")
	t.eq(gm.stats.seats[0].cards_played, 1)


func test_skip(t) -> void:
	var gm := _uno()
	var skipped := []
	gm.event.connect(func(ev): if ev.type == "turn_skipped": skipped.append(ev.seat))
	gm.start()
	t.ok(_card(gm, Cards.SKIP).ok)
	t.ok(_mv(gm, "e2e4").ok)
	t.eq(gm.current_seat(), 0, "seat 0 again")
	t.eq(skipped, [1])
	t.eq(gm.board.side, Piece.WHITE)


func test_skip_cancelled_by_check(t) -> void:
	var gm := _uno("4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
	gm.start()
	t.ok(_card(gm, Cards.SKIP).ok)
	t.ok(_mv(gm, "a1a8").ok)
	t.eq(gm.current_seat(), 1)


func test_shield_blocks(t) -> void:
	var gm := _uno()
	var blocked := []
	gm.event.connect(func(ev): if ev.type == "card_blocked": blocked.append(ev.card))
	gm.start()
	t.ok(_mv(gm, "e2e4").ok)
	t.ok(_card(gm, Cards.SHIELD).ok)
	t.ok(_mv(gm, "e7e5").ok)
	t.ok(_card(gm, Cards.FREEZE, {"piece_type": Piece.KNIGHT}).ok)
	t.eq(blocked, [Cards.FREEZE])
	t.ok(_mv(gm, "d2d4").ok)
	t.ok(_mv(gm, "g8f6").ok, "knights not frozen")


func test_freeze_filters(t) -> void:
	var gm := _uno()
	gm.start()
	gm.mode.hands[1] = []   # keep seat 1 below the 7-card discard
	t.ok(_card(gm, Cards.FREEZE, {"piece_type": Piece.KNIGHT}).ok)
	t.ok(_mv(gm, "e2e4").ok)
	t.ok(not _mv(gm, "g8f6").ok, "frozen turn 1")
	t.ok(_mv(gm, "e7e5").ok)
	t.ok(_mv(gm, "d2d4").ok)
	t.ok(not _mv(gm, "g8f6").ok, "frozen turn 2")
	t.ok(_mv(gm, "d7d6").ok)
	t.ok(_mv(gm, "a2a3").ok)
	t.ok(_mv(gm, "g8f6").ok, "thawed")
	t.eq(_card(gm, Cards.FREEZE, {"piece_type": Piece.KING}).error, "bad_piece_type")


func test_freeze_ignored_when_no_moves(t) -> void:
	var gm := _uno("k7/P7/K7/8/8/8/8/7n b - - 0 1")
	gm.mode.freeze[1] = {"type": Piece.KNIGHT, "turns": 2}
	gm.start()
	t.ok(not gm.over, "no fake stalemate")
	t.ok(gm.legal_moves().size() > 0)


func test_plus2(t) -> void:
	var gm := _uno()
	gm.start()
	t.ok(_card(gm, Cards.PLUS2).ok)
	t.ok(_mv(gm, "e2e4").ok)
	t.ok(_mv(gm, "e7e5").ok)
	t.eq(gm.current_seat(), 1, "second move")
	gm.mode.hands[1] = [Cards.SHIELD]
	t.eq(gm.submit(1, {"type": "play_card", "index": 0}).error, "card_after_move")
	t.ok(_mv(gm, "d7d6").ok)
	t.eq(gm.current_seat(), 0)


func test_reverse_swaps_control(t) -> void:
	var gm := _uno()
	gm.start()
	gm.mode.hands[1] = []   # keep seat 1 below the 7-card discard
	t.ok(_card(gm, Cards.REVERSE).ok)
	t.eq(gm.board.side, Piece.BLACK, "seat 0 now black")
	for u in ["e7e5", "e2e4", "d7d6", "d2d4", "g8f6", "g1f3"]:
		t.ok(_mv(gm, u).ok, u)
	t.eq(gm.current_seat(), 0)
	t.eq(gm.board.side, Piece.WHITE, "back to white")


func test_pawn_storm(t) -> void:
	var gm := _uno("4k3/8/8/8/8/4P3/8/4K3 w - - 0 1")
	gm.start()
	t.ok(not gm.submit(0, {"type": "move", "uci": "e3e5"}).ok, "needs card")
	t.ok(_card(gm, Cards.PAWN_STORM).ok)
	t.ok(_mv(gm, "e3e5").ok)


func test_wild_promote_mate(t) -> void:
	var gm := _uno("k7/2K5/8/8/8/8/P7/8 w - - 0 1")
	gm.start()
	t.eq(_card(gm, Cards.WILD_PROMOTE, {"square": "c7", "promo": "q"}).error, "bad_square")
	t.ok(_card(gm, Cards.WILD_PROMOTE, {"square": "a2", "promo": "q"}).ok)
	t.ok(gm.over)
	t.eq(gm.result, {"winner_seat": 0, "reason": "checkmate"})
	t.eq(gm.stats.seats[0].final_card, Cards.WILD_PROMOTE)


func test_time_steal(t) -> void:
	var gm := _uno()
	gm.start()
	t.ok(_card(gm, Cards.TIME_STEAL).ok)
	t.eq(gm.clock_ms[0], 330000)
	t.eq(gm.clock_ms[1], 270000)


func test_mirror(t) -> void:
	var gm := _uno()
	gm.start()
	t.ok(_card(gm, Cards.MIRROR).ok)
	t.ok(_mv(gm, "e2e4").ok)
	t.ok(_mv(gm, "g8f6").ok)
	t.eq(gm.board.squares[Move.sq_from_name("f3")], Piece.make(Piece.KNIGHT, Piece.WHITE))
	t.eq(gm.current_seat(), 0)
	t.eq(gm.board.side, Piece.WHITE)


func test_fog_flags_opponent(t) -> void:
	var gm := _uno()
	gm.start()
	t.ok(_card(gm, Cards.FOG).ok)
	t.ok(_mv(gm, "e2e4").ok)
	t.ok(gm.mode.fog_on[1], "black is fogged on its turn")
	t.eq(gm.mode.ai_depth_penalty(gm, 1), 1)
	t.ok(_mv(gm, "e7e5").ok)
	t.ok(not gm.mode.fog_on[1], "cleared after turn")


func test_deck_deterministic(t) -> void:
	var a := _uno("", 99)
	var b := _uno("", 99)
	t.eq(a.mode.hands, b.mode.hands)
	t.eq(a.mode.deck, b.mode.deck)
	var counts := {}
	for c in Cards.build_deck(SeededRng.new(5)):
		counts[c] = counts.get(c, 0) + 1
	t.eq(counts[Cards.PLUS4], 3)
	t.eq(counts[Cards.SKIP], 12)


# ---- final-review regressions

func test_extra_moves_end_when_mover_has_no_move(t) -> void:
	var gm := _uno("k5r1/8/3b4/8/7p/8/7P/7K w - - 0 1")
	gm.mode.extra_moves[0] = 2
	gm.start()
	t.ok(_mv(gm, "h2h3").ok)
	t.eq(gm.current_seat(), 1, "sequence ends instead of stalling")
	t.ok(not gm.over)
	t.ok(gm.legal_moves().size() > 0, "black can move")


func test_reverse_rejected_when_swap_has_no_move(t) -> void:
	var gm := _uno("k7/p1K5/P7/8/8/8/8/8 w - - 0 1")
	gm.start()
	gm.mode.hands[0] = [Cards.REVERSE]
	t.eq(gm.submit(0, {"type": "play_card", "index": 0}).error, "reverse_not_possible")
	t.eq(gm.mode.hands[0].size(), 1, "card kept")
	t.eq(gm.board.side, Piece.WHITE)


func test_wild_promote_in_check_rejected(t) -> void:
	var gm := _uno("k7/8/8/8/8/8/P7/4K2r w - - 0 1")
	gm.start()
	gm.mode.hands[0] = [Cards.WILD_PROMOTE]
	t.eq(gm.submit(0, {"type": "play_card", "index": 0, "square": "a2", "promo": "q"}).error, "in_check")
	t.eq(gm.mode.hands[0].size(), 1, "card kept")
	t.ok(not gm.mode.card_played)


func test_wild_promote_mate_credits_new_piece(t) -> void:
	var gm := _uno("6rk/5Ppp/8/8/8/8/8/K7 w - - 0 1")
	gm.start()
	t.ok(_card(gm, Cards.WILD_PROMOTE, {"square": "f7", "promo": "n"}).ok)
	t.eq(gm.result.reason, "checkmate")
	t.eq(gm.stats.seats[0].mate_piece, Piece.KNIGHT)
	t.eq(gm.board.halfmove, 0)
