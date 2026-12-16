extends RefCounted


func _play(b: Board, ucis: Array) -> String:
	var san := ""
	for u in ucis:
		var m := b.find_uci(u)
		assert(m != 0, "illegal " + u)
		san = b.san(m)
		b.make_move(m)
	return san


func test_fools_mate(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	var san := _play(b, ["f2f3", "e7e5", "g2g4", "d8h4"])
	t.eq(b.status(), "checkmate")
	t.eq(san, "Qh4#")


func test_stalemate(t) -> void:
	t.eq(Board.from_fen("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1").status(), "stalemate")


func test_fifty(t) -> void:
	t.eq(Board.from_fen("4k3/8/8/8/8/8/8/R3K3 w - - 100 80").status(), "fifty")


func test_threefold(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	_play(b, ["g1f3", "g8f6", "f3g1", "f6g8"])
	t.eq(b.status(), "ongoing", "twice")
	_play(b, ["g1f3", "g8f6", "f3g1", "f6g8"])
	t.eq(b.repetition_count(), 3)
	t.eq(b.status(), "threefold")


func test_insufficient(t) -> void:
	t.ok(Board.from_fen("4k3/8/8/8/8/8/8/4K3 w - - 0 1").is_insufficient_material(), "KvK")
	t.ok(Board.from_fen("4k3/8/8/8/8/8/8/2N1K3 w - - 0 1").is_insufficient_material(), "KNvK")
	t.ok(not Board.from_fen("4k3/8/8/8/8/8/8/R3K3 w - - 0 1").is_insufficient_material(), "KRvK")
	# bishops on c1 (dark) and c8 (light): opposite colours -> mate possible
	t.ok(not Board.from_fen("2b1k3/8/8/8/8/8/8/2B1K3 w - - 0 1").is_insufficient_material(), "opposite bishops")
	# c1 (dark) and f8 (dark): same colour -> insufficient
	t.ok(Board.from_fen("4kb2/8/8/8/8/8/8/2B1K3 w - - 0 1").is_insufficient_material(), "same bishops")
	t.ok(Board.from_fen("4k3/8/8/8/8/8/8/R3K3 w - - 0 1").has_mating_material(Piece.WHITE))
	t.ok(not Board.from_fen("4k3/8/8/8/8/8/8/R3K3 w - - 0 1").has_mating_material(Piece.BLACK))


func test_san_disambiguation(t) -> void:
	var b := Board.from_fen("R7/8/8/8/8/8/7k/R3K3 w - - 0 1")
	t.eq(b.san(b.find_uci("a1a4")), "R1a4")
	b = Board.from_fen("4k3/8/8/8/8/8/8/R4RK1 w - - 0 1")
	t.eq(b.san(b.find_uci("a1d1")), "Rad1")


func test_san_castle_promo(t) -> void:
	var b := Board.from_fen("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
	t.eq(b.san(b.find_uci("e1g1")), "O-O")
	t.eq(b.san(b.find_uci("e1c1")), "O-O-O")
	b = Board.from_fen("8/4P1k1/8/8/8/8/8/4K3 w - - 0 1")
	t.eq(b.san(b.find_uci("e7e8q")), "e8=Q")
	b = Board.from_fen("8/4P1k1/8/8/8/8/8/4K3 w - - 0 1")
	t.eq(b.san(b.find_uci("e7e8n")), "e8=N+")
	b = Board.from_fen("8/4P3/8/8/8/8/8/k3K3 w - - 0 1")
	t.eq(b.san(b.find_uci("e7e8n")), "e8=N")


func test_threefold_after_double_step(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	_play(b, ["e2e4", "g8f6", "g1f3", "f6g8", "f3g1", "g8f6", "g1f3", "f6g8", "f3g1"])
	t.eq(b.status(), "threefold")


func test_ep_only_when_capturable(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	_play(b, ["e2e4"])
	t.eq(b.ep, -1, "no black pawn can capture")
	b = Board.from_fen("4k3/8/8/8/3p4/8/4P3/4K3 w - - 0 1")
	_play(b, ["e2e4"])
	t.eq(Move.sq_name(b.ep), "e3")
	t.ok(b.find_uci("d4e3") != 0, "en passant still works")
