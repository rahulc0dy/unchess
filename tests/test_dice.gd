extends RefCounted

const TM := preload("res://tests/test_match.gd")


func _dice(fen := "", forced := []) -> GameMatch:
	var gm := TM.make_match("dice", "blitz_5_0", fen)
	gm.mode.forced.append_array(forced)
	return gm


func _types(gm: GameMatch) -> Array:
	var out := []
	for m in gm.legal_moves():
		var ty := Piece.type_of(gm.board.squares[Move.from_sq(m)])
		if not ty in out:
			out.append(ty)
	return out


func test_die_tables(t) -> void:
	var moves := []
	for d in range(1, 7):
		moves.append(DiceMode.moves_for(d))
	t.eq(moves, [1, 1, 2, 2, 3, 1])
	t.eq(DiceMode.piece_for(1), Piece.PAWN)
	t.eq(DiceMode.piece_for(2), Piece.KNIGHT)
	t.eq(DiceMode.piece_for(6), Piece.KING)


func test_filter_by_piece(t) -> void:
	var gm := _dice("", [1, 2])
	gm.start()
	t.eq(gm.legal_moves().size(), 4)
	t.eq(_types(gm), [Piece.KNIGHT])
	t.ok(not gm.submit(0, {"type": "move", "uci": "e2e4"}).ok, "pawn rejected")


func test_two_moves_same_seat(t) -> void:
	var gm := _dice("", [3, 1, 1, 1])
	var started := []
	gm.event.connect(func(ev): if ev.type == "turn_started": started.append(ev.seat))
	gm.start()
	t.ok(gm.submit(0, {"type": "move", "uci": "e2e4"}).ok)
	t.eq(gm.current_seat(), 0, "still seat 0")
	t.ok(gm.submit(0, {"type": "move", "uci": "d2d4"}).ok)
	t.eq(gm.current_seat(), 1)
	t.eq(started, [0, 1])


func test_sequence_ends_on_check(t) -> void:
	var gm := _dice("8/8/8/4k3/8/8/3P4/4K3 w - - 0 1", [3, 1])
	gm.start()
	t.ok(gm.submit(0, {"type": "move", "uci": "d2d4"}).ok)
	t.eq(gm.current_seat(), 1, "check ends sequence")


func test_reroll_then_skip(t) -> void:
	var gm := _dice("", [1, 3, 5, 1, 1])
	var evs := []
	gm.event.connect(func(ev): evs.append(ev.type))
	gm.start()
	t.ok("dice_rerolled" in evs, "rerolled")
	t.ok("turn_skipped" in evs, "skipped")
	t.eq(gm.current_seat(), 1)
	t.eq(gm.board.side, Piece.BLACK)


func test_in_check_ignores_dice(t) -> void:
	var gm := _dice("4k3/8/8/8/8/8/8/4K2r w - - 0 1", [1, 1])
	gm.start()
	t.ok(not gm.over)
	t.eq(gm.mode.piece_type, 0)
	t.eq(gm.mode.moves_left, 1)
	t.ok(gm.legal_moves().size() > 0)


func test_true_stalemate_in_dice(t) -> void:
	var gm := _dice("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1", [1, 1])
	gm.start()
	t.ok(gm.over)
	t.eq(gm.result.reason, "stalemate")


func test_dice_stats(t) -> void:
	var gm := _dice("", [6, 6])
	gm.start()
	var s: Dictionary = gm.stats.seats[0]
	t.eq(s.dice_free_rolls, 1)
	t.eq(s.dice_king_rolls, 1)
	t.eq(gm.mode.piece_type, 0, "free roll = any piece")
	gm = _dice("", [5, 1])
	gm.start()
	for u in ["e2e4", "d2d4", "c2c4"]:
		t.ok(gm.submit(0, {"type": "move", "uci": u}).ok, u)
	t.eq(gm.stats.seats[0].triple_turns, 1)
	t.eq(gm.current_seat(), 1)
