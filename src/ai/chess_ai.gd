class_name ChessAI
extends RefCounted
## Alpha-beta search (negamax + quiescence) with material and piece-square
## tables. Plain chess rules below the root; the root is limited to the
## mode-filtered candidate moves the match allows.

const INF := 1000000
const MATE := 100000

# Piece-square tables written rank 8 first (white's view).
const PST := {
	1: [0, 0, 0, 0, 0, 0, 0, 0,
		50, 50, 50, 50, 50, 50, 50, 50,
		10, 10, 20, 30, 30, 20, 10, 10,
		5, 5, 10, 25, 25, 10, 5, 5,
		0, 0, 0, 20, 20, 0, 0, 0,
		5, -5, -10, 0, 0, -10, -5, 5,
		5, 10, 10, -20, -20, 10, 10, 5,
		0, 0, 0, 0, 0, 0, 0, 0],
	2: [-50, -40, -30, -30, -30, -30, -40, -50,
		-40, -20, 0, 0, 0, 0, -20, -40,
		-30, 0, 10, 15, 15, 10, 0, -30,
		-30, 5, 15, 20, 20, 15, 5, -30,
		-30, 0, 15, 20, 20, 15, 0, -30,
		-30, 5, 10, 15, 15, 10, 5, -30,
		-40, -20, 0, 5, 5, 0, -20, -40,
		-50, -40, -30, -30, -30, -30, -40, -50],
	3: [-20, -10, -10, -10, -10, -10, -10, -20,
		-10, 0, 0, 0, 0, 0, 0, -10,
		-10, 0, 5, 10, 10, 5, 0, -10,
		-10, 5, 5, 10, 10, 5, 5, -10,
		-10, 0, 10, 10, 10, 10, 0, -10,
		-10, 10, 10, 10, 10, 10, 10, -10,
		-10, 5, 0, 0, 0, 0, 5, -10,
		-20, -10, -10, -10, -10, -10, -10, -20],
	4: [0, 0, 0, 0, 0, 0, 0, 0,
		5, 10, 10, 10, 10, 10, 10, 5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		0, 0, 0, 5, 5, 0, 0, 0],
	5: [-20, -10, -10, -5, -5, -10, -10, -20,
		-10, 0, 0, 0, 0, 0, 0, -10,
		-10, 0, 5, 5, 5, 5, 0, -10,
		-5, 0, 5, 5, 5, 5, 0, -5,
		0, 0, 5, 5, 5, 5, 0, -5,
		-10, 5, 5, 5, 5, 5, 0, -10,
		-10, 0, 5, 0, 0, 0, 0, -10,
		-20, -10, -10, -5, -5, -10, -10, -20],
	6: [-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-20, -30, -30, -40, -40, -30, -30, -20,
		-10, -20, -20, -20, -20, -20, -20, -10,
		20, 20, 0, 0, 0, 0, 20, 20,
		20, 30, 10, 0, 0, 10, 30, 20],
}

const NOISE := {1: 80, 2: 25, 3: 0}
const NODE_BUDGET := {1: 4000, 2: 20000, 3: 60000}


static func depth_for(difficulty: int) -> int:
	return clampi(difficulty, 1, 3)


## Static evaluation from the side to move's point of view.
static func evaluate(b: Board) -> int:
	var score := 0
	for sq in 64:
		var p := b.squares[sq]
		if p == 0:
			continue
		var t := Piece.type_of(p)
		var f := sq % 8
		var r := sq / 8
		var v: int = Piece.VALUE[t]
		if Piece.color_of(p) == Piece.WHITE:
			score += v + PST[t][(7 - r) * 8 + f]
		else:
			score -= v + PST[t][r * 8 + f]
	return score if b.side == Piece.WHITE else -score


## Best move among `candidates` (must be legal in `board`). `board` is not modified.
static func choose_move(board: Board, candidates: Array[int], depth: int, rng: SeededRng, noise := 0, budget := 60000) -> int:
	if candidates.is_empty():
		return 0
	if candidates.size() == 1:
		return candidates[0]
	var b := board.clone()
	var ctx := {"nodes": 0, "budget": budget}
	var best: int = candidates[0]
	for d in range(1, maxi(depth, 1) + 1):
		var ordered := _order(b, candidates, best)
		var best_score := -INF
		var best_list: Array[int] = []
		var aborted := false
		for m in ordered:
			b.make_move(m)
			var sc := -_search(b, d - 1, -INF, INF, 1, ctx)
			b.undo_move()
			if noise > 0:
				sc += rng.range_int(0, noise)
			if sc > best_score:
				best_score = sc
				best_list = [m]
			elif sc == best_score:
				best_list.append(m)
			if d > 1 and ctx.nodes > ctx.budget:
				aborted = true
				break
		if aborted:
			break
		best = best_list[rng.range_int(0, best_list.size() - 1)]
		if best_score > MATE - 100:
			break
	return best


static func _search(b: Board, depth: int, alpha: int, beta: int, ply: int, ctx: Dictionary) -> int:
	ctx.nodes += 1
	if depth <= 0:
		return _quiesce(b, alpha, beta, ctx, 0)
	var us := b.side
	var legal := 0
	var best := -INF
	for m in _order(b, b.pseudo_moves(), 0):
		if Move.has(m, Move.CAPTURE) and Piece.type_of(b.squares[Move.to_sq(m)]) == Piece.KING:
			continue
		b.make_move(m)
		if b.in_check(us):
			b.undo_move()
			continue
		legal += 1
		var sc := -_search(b, depth - 1, -beta, -alpha, ply + 1, ctx)
		b.undo_move()
		if sc > best:
			best = sc
		if sc > alpha:
			alpha = sc
		if alpha >= beta:
			break
	if legal == 0:
		return -MATE + ply if b.in_check(us) else 0
	return best


static func _quiesce(b: Board, alpha: int, beta: int, ctx: Dictionary, qd: int) -> int:
	ctx.nodes += 1
	var stand := evaluate(b)
	if stand >= beta or qd >= 4:
		return stand
	if stand > alpha:
		alpha = stand
	var us := b.side
	var caps := PackedInt32Array()
	for m in b.pseudo_moves():
		if Move.has(m, Move.CAPTURE) or Move.promo(m) == Piece.QUEEN:
			caps.append(m)
	for m in _order(b, caps, 0):
		if Move.has(m, Move.CAPTURE) and Piece.type_of(b.squares[Move.to_sq(m)]) == Piece.KING:
			continue
		b.make_move(m)
		if b.in_check(us):
			b.undo_move()
			continue
		var sc := -_quiesce(b, -beta, -alpha, ctx, qd + 1)
		b.undo_move()
		if sc >= beta:
			return sc
		if sc > alpha:
			alpha = sc
	return alpha


## MVV-LVA ordering; `first` (if present) goes to the front.
static func _order(b: Board, moves, first: int) -> Array[int]:
	var scored: Array = []
	for m in moves:
		var s := 0
		if m == first:
			s = 1000000
		else:
			var victim := b.captured_by(m) if Move.has(m, Move.CAPTURE) else 0
			if victim != 0:
				s = 10 * int(Piece.VALUE[Piece.type_of(victim)]) - int(Piece.VALUE[Piece.type_of(b.squares[Move.from_sq(m)])]) / 10 + 1000
			if Move.promo(m) != 0:
				s += int(Piece.VALUE[Move.promo(m)])
		scored.append([s, m])
	scored.sort_custom(func(a, c): return a[0] > c[0])
	var out: Array[int] = []
	for e in scored:
		out.append(e[1])
	return out


# ---------------------------------------------------------------- Uno Chess decisions

const CARD_VALUE := {
	Cards.PLUS4: 0, Cards.PLUS2: 1, Cards.REVERSE: 2, Cards.FOG: 3, Cards.MIRROR: 4, Cards.PAWN_STORM: 5,
	Cards.SHIELD: 6, Cards.TIME_STEAL: 6, Cards.SKIP: 7, Cards.FREEZE: 7, Cards.WILD_PROMOTE: 9,
}
const PLAY_CHANCE := {1: 40, 2: 60, 3: 75}


## A play_card command for `seat`, or {} to play no card this turn.
static func choose_card(gm: GameMatch, seat: int, difficulty: int, rng: SeededRng) -> Dictionary:
	var mode = gm.mode
	if not mode is UnoMode or mode.card_played or gm.turn_moves > 0 or gm.awaiting() != "move":
		return {}
	var hand: Array = mode.hands[seat]
	if hand.is_empty():
		return {}
	var my_color := gm.color_for_seat(seat)
	var opp := 1 - seat
	# 1. Wild Promote that mates, or that makes a queen on the 6th/7th rank
	var wi := hand.find(Cards.WILD_PROMOTE)
	if wi >= 0:
		var best_sq := -1
		for sq in 64:
			if gm.board.squares[sq] != Piece.make(Piece.PAWN, my_color):
				continue
			var b := gm.board.clone()
			b.set_piece(sq, Piece.make(Piece.QUEEN, my_color))
			if b.in_check(my_color):
				continue
			b.set_side(1 - my_color)
			if b.status() == "checkmate":
				return {"type": "play_card", "index": wi, "square": Move.sq_name(sq), "promo": "q"}
			var rel_rank := sq / 8 if my_color == Piece.WHITE else 7 - sq / 8
			if rel_rank >= 5 and not b.in_check(1 - my_color):
				best_sq = sq
		if best_sq >= 0 and difficulty >= 2:
			return {"type": "play_card", "index": wi, "square": Move.sq_name(best_sq), "promo": "q"}
	if rng.range_int(1, 100) > PLAY_CHANCE.get(difficulty, 50):
		return {}
	var prefs: Array = []
	if gm.clock_ms[seat] < gm.clock_ms[opp]:
		prefs.append(Cards.TIME_STEAL)
	if not mode.shield[seat]:
		prefs.append(Cards.SHIELD)
	prefs.append_array([Cards.FREEZE, Cards.SKIP, Cards.MIRROR, Cards.FOG, Cards.TIME_STEAL])
	if not Cards.PLUS_TARGETS_OPPONENT:
		prefs.push_front(Cards.PLUS2)
		prefs.push_front(Cards.PLUS4)
	if difficulty == 1:
		prefs.append(Cards.REVERSE)
	for c in prefs:
		var i := hand.find(c)
		if i < 0:
			continue
		if c == Cards.FREEZE:
			return {"type": "play_card", "index": i, "piece_type": _best_freeze_target(gm, opp)}
		return {"type": "play_card", "index": i}
	return {}


static func _best_freeze_target(gm: GameMatch, opp: int) -> int:
	var color := gm.color_for_seat(opp)
	for t in [Piece.QUEEN, Piece.ROOK, Piece.KNIGHT, Piece.BISHOP]:
		for sq in 64:
			if gm.board.squares[sq] == Piece.make(t, color):
				return t
	return Piece.PAWN


static func choose_discard(gm: GameMatch, seat: int) -> int:
	var hand: Array = gm.mode.hands[seat]
	var best := 0
	for i in hand.size():
		if CARD_VALUE.get(hand[i], 5) < CARD_VALUE.get(hand[best], 5):
			best = i
	return best
