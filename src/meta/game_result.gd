class_name GameResult
extends RefCounted
## Plain-data record of a finished game from one seat's point of view.
## This is what the client reports to the backend (online: the server builds
## its own from the authoritative match).


static func from_match(gm: GameMatch, seat: int) -> Dictionary:
	var opp := 1 - seat
	var w: int = gm.result.winner_seat
	var outcome := "draw"
	if w == seat:
		outcome = "win"
	elif w == opp:
		outcome = "loss"
	var stats: Dictionary = gm.stats.seats[seat].duplicate(true)
	var opp_player: Dictionary = gm.config.players[opp] if gm.config.players.size() > opp else {}
	var difficulty: int = int(opp_player.get("difficulty", 1))
	var my_moves: int = int(stats.moves)
	var b := gm.board
	var my_color := seat   # pieces belong to the seat that started with that colour
	var counts := [0, 0]
	var pawn_rank4 := false
	for sq in 64:
		var p := b.squares[sq]
		if p == 0:
			continue
		counts[Piece.color_of(p)] += 1
		if Piece.color_of(p) == my_color and Piece.type_of(p) == Piece.PAWN:
			var rel := sq / 8 if my_color == Piece.WHITE else 7 - sq / 8
			if rel >= 3:
				pawn_rank4 = true
	var checkmate: bool = gm.result.reason == "checkmate"
	return {
		"mode": gm.config.mode,
		"time_control": gm.config.time_control,
		"category": TimeControls.category(gm.config.time_control),
		"outcome": outcome,
		"reason": gm.result.reason,
		"rated": gm.config.rated,
		"opponent_kind": opp_player.get("kind", "ai"),
		"difficulty": difficulty,
		"opponent_rating": Elo.AI_RATING.get(difficulty, 1200),
		"moves": my_moves,
		"duration_ms": gm.elapsed_ms,
		"time_used_ms": gm.time_used_ms[seat],
		"quick_mate": outcome == "win" and checkmate and my_moves < Economy.QUICK_MATE_MOVES,
		"mate_piece": int(stats.mate_piece) if outcome == "win" and checkmate else 0,
		"endgame": counts[0] < 5 and counts[1] < 5,
		"comeback": int(stats.min_pieces) <= 1,
		"pawn_rank4_alive": pawn_rank4 or int(stats.promotions) > 0,
		"final_card": int(stats.final_card),
		"stats": stats,
		"opp_stats": gm.stats.seats[opp].duplicate(true),
		"san": gm.move_log.map(func(e): return e.san),
		"seed": gm.config.seed,
	}
