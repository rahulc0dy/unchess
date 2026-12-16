extends RefCounted

const TM := preload("res://tests/test_match.gd")


func test_takes_free_queen(t) -> void:
	var b := Board.from_fen("4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1")
	var m := ChessAI.choose_move(b, b.legal_moves(), 1, SeededRng.new(1))
	t.eq(Move.to_uci(m), "d1d5")


func test_finds_mate_in_one(t) -> void:
	var b := Board.from_fen("6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1")
	var m := ChessAI.choose_move(b, b.legal_moves(), 2, SeededRng.new(1))
	t.eq(Move.to_uci(m), "a1a8")


func test_respects_candidates(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	var knights: Array[int] = []
	for m in b.legal_moves():
		if Piece.type_of(b.squares[Move.from_sq(m)]) == Piece.KNIGHT:
			knights.append(m)
	var m := ChessAI.choose_move(b, knights, 2, SeededRng.new(1))
	t.ok(m in knights)


func test_board_untouched(t) -> void:
	var b := Board.from_fen(TM.make_match().board.to_fen())
	var fen := b.to_fen()
	ChessAI.choose_move(b, b.legal_moves(), 3, SeededRng.new(3))
	t.eq(b.to_fen(), fen)


func test_ai_vs_ai_each_mode(t) -> void:
	for mode in ["standard", "dice", "uno"]:
		var gm := TM.make_match(mode, "rapid_10_0", "", 11)
		gm.start()
		var rngs := [SeededRng.new(1), SeededRng.new(2)]
		var steps := 0
		while not gm.over and steps < 400:
			var seat := gm.current_seat()
			var cmd := AIController.decide(gm, seat, 1, rngs[seat])
			if cmd.is_empty():
				t.fail("%s: no command at step %d (awaiting %s)" % [mode, steps, gm.awaiting()])
				break
			var r := gm.submit(seat, cmd)
			if not r.ok:
				t.fail("%s: %s rejected: %s" % [mode, str(cmd), r.error])
				break
			steps += 1
		t.ok(gm.over or steps >= 400, mode)
