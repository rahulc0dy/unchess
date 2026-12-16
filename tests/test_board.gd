extends RefCounted

const KIWIPETE := "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
const POS3 := "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"
const POS4 := "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"


func test_fen_roundtrip(t) -> void:
	t.eq(Board.from_fen(Board.START_FEN).to_fen(), Board.START_FEN)
	t.eq(Board.from_fen(KIWIPETE).to_fen(), KIWIPETE)


func test_perft_start(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	t.eq(b.perft(1), 20, "d1")
	t.eq(b.perft(2), 400, "d2")
	t.eq(b.perft(3), 8902, "d3")


func test_perft_kiwipete(t) -> void:
	var b := Board.from_fen(KIWIPETE)
	t.eq(b.perft(1), 48, "d1")
	t.eq(b.perft(2), 2039, "d2")


func test_perft_pos3(t) -> void:
	var b := Board.from_fen(POS3)
	t.eq(b.perft(1), 14, "d1")
	t.eq(b.perft(2), 191, "d2")
	t.eq(b.perft(3), 2812, "d3")


func test_perft_pos4(t) -> void:
	var b := Board.from_fen(POS4)
	t.eq(b.perft(1), 6, "d1")
	t.eq(b.perft(2), 264, "d2")


func test_undo_restores(t) -> void:
	var b := Board.from_fen(KIWIPETE)
	for m in b.legal_moves():
		b.make_move(m)
		b.undo_move()
		if not t.eq(b.to_fen(), KIWIPETE, Move.to_uci(m)):
			return
	t.eq(b.repetition_count(), 1)


func test_pawn_storm(t) -> void:
	var b := Board.from_fen("4k3/8/8/8/8/4P3/8/4K3 w - - 0 1")
	var m := b.find_uci("e3e5", {"pawn_storm": true})
	t.ok(m != 0, "storm move exists")
	t.ok(Move.has(m, Move.STORM), "storm flag")
	t.eq(b.find_uci("e3e5"), 0, "not without storm")
	b.make_move(m)
	t.eq(b.ep, -1, "no ep after storm")


func test_frozen_filter(t) -> void:
	var b := Board.from_fen(Board.START_FEN)
	t.eq(b.legal_moves({"frozen": [Piece.KNIGHT]}).size(), 16)
