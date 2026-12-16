class_name DiceMode
extends ModeHandler
## Dice Chess. Die 1 = number of moves, Die 2 = piece type that must move.
## Rolls come from gm.rng (seeded) so a server can reproduce them.

const MOVES := [1, 1, 2, 2, 3, 1]   # die1 = 6 is the free roll (any piece, one move)

var die1 := 0
var die2 := 0
var moves_left := 0
var piece_type := 0      # 0 = any piece
var free := false
var in_check := false
var rerolled := false
var moves_done := 0
var forced: Array = []   # test/replay hook: values consumed before the rng


static func moves_for(d1: int) -> int:
	return MOVES[d1 - 1]


static func piece_for(d2: int) -> int:
	return d2   # 1 pawn, 2 knight, 3 bishop, 4 rook, 5 queen, 6 king


func _die(gm) -> int:
	if not forced.is_empty():
		return int(forced.pop_front())
	return gm.rng.range_int(1, 6)


func on_turn_start(gm) -> void:
	var seat: int = gm.turn_seat
	var s: Dictionary = gm.stats.seats[seat]
	die1 = _die(gm)
	die2 = _die(gm)
	rerolled = false
	moves_done = 0
	in_check = gm.board.in_check(gm.board.side)
	free = die1 == 6
	s.dice_turns += 1
	if die2 == 6:
		s.dice_king_rolls += 1
	if free:
		s.dice_free_rolls += 1
	if die1 == 1 and die2 == 1:
		s.snake_streak += 1
		s.snake_streak_max = maxi(s.snake_streak_max, s.snake_streak)
	else:
		s.snake_streak = 0
	if in_check or free:
		moves_left = 1
		piece_type = 0
	else:
		moves_left = moves_for(die1)
		piece_type = piece_for(die2)
	if moves_left >= 2:
		s.dice_multi_turns += 1
	else:
		s.all_multi = false
	gm.emit_event({"type": "dice_rolled", "seat": seat, "die1": die1, "die2": die2, "moves": moves_left,
		"piece_type": piece_type, "free": free, "in_check": in_check})
	if gm.legal_moves().is_empty():
		rerolled = true
		die2 = _die(gm)
		piece_type = piece_for(die2)
		gm.emit_event({"type": "dice_rerolled", "seat": seat, "die2": die2, "piece_type": piece_type})
		if gm.legal_moves().is_empty():
			gm.skip_turn("no_dice_move")


func filter_moves(gm, moves: Array[int]) -> Array[int]:
	if piece_type == 0:
		return moves
	var out: Array[int] = []
	for m in moves:
		if Piece.type_of(gm.board.squares[Move.from_sq(m)]) == piece_type:
			out.append(m)
	return out


func after_move(gm, _m: int) -> bool:
	moves_done += 1
	moves_left -= 1
	if moves_done == 3:
		gm.stats.seats[gm.turn_seat].triple_turns += 1
	if moves_left <= 0:
		return false
	# is there still a move of the rolled type for the mover?
	var b: Board = gm.board.clone()
	b.set_side(1 - b.side)
	return not filter_moves(gm, b.legal_moves()).is_empty()   # same squares as gm.board


func on_game_over(gm) -> void:
	if gm.result.reason == "checkmate" and gm.result.winner_seat >= 0:
		var w: int = gm.result.winner_seat
		if w == gm.last_mover_seat and moves_done == 3:
			gm.stats.seats[w].triple_mate = true


func snapshot() -> Dictionary:
	return {"die1": die1, "die2": die2, "moves_left": moves_left, "piece_type": piece_type, "free": free, "in_check": in_check}
