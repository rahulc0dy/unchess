class_name MatchStats
extends RefCounted
## Per-seat counters the meta layer (quests, achievements) reads after a game.

var seats: Array = [_blank(), _blank()]


static func _blank() -> Dictionary:
	return {
		"captures": 0,
		"captured_types": {},      # piece type (as string key) -> count
		"pawn_captures": 0,
		"promotions": 0,
		"promoted_queen": 0,
		"castled": false,
		"lost_queen": false,
		"pieces_lost": 0,
		"moves": 0,
		"mate_piece": 0,
		"cards_played": 0,
		"card_types": {},          # card id (string) -> count
		"max_hand": 0,
		"dice_king_rolls": 0,
		"dice_free_rolls": 0,
		"dice_turns": 0,
		"dice_multi_turns": 0,
		"triple_turns": 0,
		"triple_mate": false,
		"snake_streak": 0,
		"snake_streak_max": 0,
		"all_multi": true,
		"final_card": -1,
		"min_pieces": 99,          # fewest non-king pieces this seat's colour had
	}


## Called by GameMatch after each chess move. `moved` and `captured` are piece codes.
func on_move(seat: int, m: int, moved: int, captured: int) -> void:
	var s: Dictionary = seats[seat]
	s.moves += 1
	if captured != 0:
		s.captures += 1
		var key := str(Piece.type_of(captured))
		s.captured_types[key] = s.captured_types.get(key, 0) + 1
		if Piece.type_of(moved) == Piece.PAWN:
			s.pawn_captures += 1
		# pieces belong to the seat that started with that colour
		var owner: Dictionary = seats[Piece.color_of(captured)]
		owner.pieces_lost += 1
		if Piece.type_of(captured) == Piece.QUEEN:
			owner.lost_queen = true
	if Move.promo(m) != 0:
		s.promotions += 1
		if Move.promo(m) == Piece.QUEEN:
			s.promoted_queen += 1
	if Move.has(m, Move.CASTLE):
		s.castled = true


## Track the fewest non-king pieces each starting colour has had.
func track_material(b: Board) -> void:
	var counts := [0, 0]
	for sq in 64:
		var p := b.squares[sq]
		if p != 0 and Piece.type_of(p) != Piece.KING:
			counts[Piece.color_of(p)] += 1
	for c in 2:
		seats[c].min_pieces = mini(seats[c].min_pieces, counts[c])


func to_dict() -> Array:
	return seats.duplicate(true)
