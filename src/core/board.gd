class_name Board
extends RefCounted
## Pure chess position: FEN, legal move generation, make/undo, attacks,
## game-ending rules and SAN. No scene/Node dependencies.

const START_FEN := "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

const WK := 1
const WQ := 2
const BK := 4
const BQ := 8

const ORTHO := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const DIAG := [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]

static var KNIGHT_T: Array = []   # sq -> PackedInt32Array
static var KING_T: Array = []     # sq -> PackedInt32Array
static var RAYS_O: Array = []     # sq -> Array[PackedInt32Array] (4 directions)
static var RAYS_D: Array = []
static var Z_PIECE: Array = []    # [piece code 0..15] -> PackedInt64Array(64)
static var Z_SIDE: int = 0
static var Z_CASTLE: PackedInt64Array
static var Z_EP: PackedInt64Array

var squares := PackedInt32Array()
var side := Piece.WHITE
var castling := 0
var ep := -1
var halfmove := 0
var fullmove := 1
var hash := 0
var _undo: Array = []           # [move, captured, castling, ep, halfmove, fullmove, side, hash]
var _hashes := PackedInt64Array()


static func _static_init() -> void:
	for sq in 64:
		var f := sq % 8
		var r := sq / 8
		var kn := PackedInt32Array()
		for d in [Vector2i(1, 2), Vector2i(2, 1), Vector2i(-1, 2), Vector2i(-2, 1), Vector2i(1, -2), Vector2i(2, -1), Vector2i(-1, -2), Vector2i(-2, -1)]:
			if _on(f + d.x, r + d.y):
				kn.append((r + d.y) * 8 + f + d.x)
		KNIGHT_T.append(kn)
		var kg := PackedInt32Array()
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				if (dx != 0 or dy != 0) and _on(f + dx, r + dy):
					kg.append((r + dy) * 8 + f + dx)
		KING_T.append(kg)
		RAYS_O.append(_rays(f, r, ORTHO))
		RAYS_D.append(_rays(f, r, DIAG))
	var rng := SeededRng.new(0xC0FFEE)
	for p in 16:
		var arr := PackedInt64Array()
		for sq in 64:
			arr.append(_z64(rng))
		Z_PIECE.append(arr)
	Z_SIDE = _z64(rng)
	Z_CASTLE = PackedInt64Array()
	for i in 16:
		Z_CASTLE.append(_z64(rng))
	Z_EP = PackedInt64Array()
	for i in 8:
		Z_EP.append(_z64(rng))


static func _z64(rng: SeededRng) -> int:
	return (rng.next_u32() << 32) ^ rng.next_u32()


static func _on(f: int, r: int) -> bool:
	return f >= 0 and f < 8 and r >= 0 and r < 8


static func _rays(f: int, r: int, dirs: Array) -> Array:
	var out := []
	for d in dirs:
		var ray := PackedInt32Array()
		var x: int = f + d.x
		var y: int = r + d.y
		while _on(x, y):
			ray.append(y * 8 + x)
			x += d.x
			y += d.y
		out.append(ray)
	return out


# ---------------------------------------------------------------- FEN / copy

static func from_fen(fen: String) -> Board:
	var b := Board.new()
	b.squares.resize(64)
	b.squares.fill(0)
	var parts := fen.strip_edges().split(" ", false)
	var rank := 7
	var file := 0
	for c in parts[0]:
		if c == "/":
			rank -= 1
			file = 0
		elif c.is_valid_int():
			file += int(c)
		else:
			var color := Piece.WHITE if c == c.to_upper() else Piece.BLACK
			b.squares[rank * 8 + file] = Piece.make(Piece.letter_to_type(c), color)
			file += 1
	b.side = Piece.BLACK if parts.size() > 1 and parts[1] == "b" else Piece.WHITE
	b.castling = 0
	if parts.size() > 2:
		for c in parts[2]:
			match c:
				"K": b.castling |= WK
				"Q": b.castling |= WQ
				"k": b.castling |= BK
				"q": b.castling |= BQ
	b.ep = Move.sq_from_name(parts[3]) if parts.size() > 3 and parts[3] != "-" else -1
	b.halfmove = int(parts[4]) if parts.size() > 4 else 0
	b.fullmove = int(parts[5]) if parts.size() > 5 else 1
	b.hash = b.compute_hash()
	b._hashes.append(b.hash)
	return b


func to_fen() -> String:
	return position_key() + " %d %d" % [halfmove, fullmove]


## FEN without the move clocks.
func position_key() -> String:
	var rows: Array[String] = []
	for r in range(7, -1, -1):
		var row := ""
		var empty := 0
		for f in 8:
			var p := squares[r * 8 + f]
			if p == 0:
				empty += 1
			else:
				if empty > 0:
					row += str(empty)
					empty = 0
				row += Piece.to_fen_char(p)
		if empty > 0:
			row += str(empty)
		rows.append(row)
	var c := ""
	if castling & WK: c += "K"
	if castling & WQ: c += "Q"
	if castling & BK: c += "k"
	if castling & BQ: c += "q"
	if c == "":
		c = "-"
	return "%s %s %s %s" % ["/".join(rows), "w" if side == Piece.WHITE else "b", c, Move.sq_name(ep) if ep >= 0 else "-"]


func clone() -> Board:
	var b := Board.new()
	b.squares = squares.duplicate()
	b.side = side
	b.castling = castling
	b.ep = ep
	b.halfmove = halfmove
	b.fullmove = fullmove
	b.hash = hash
	b._hashes = _hashes.duplicate()
	return b


func compute_hash() -> int:
	var h := 0
	for sq in 64:
		if squares[sq] != 0:
			h ^= Z_PIECE[squares[sq]][sq]
	if side == Piece.BLACK:
		h ^= Z_SIDE
	h ^= Z_CASTLE[castling]
	if ep >= 0:
		h ^= Z_EP[ep % 8]
	return h


# ---------------------------------------------------------------- edits used by game modes

## Give the move to `color` (multi-move turns). Clears en passant.
func set_side(color: int) -> void:
	side = color
	ep = -1
	hash = compute_hash()
	if _hashes.size() > 0:
		_hashes[_hashes.size() - 1] = hash


func set_piece(sq: int, p: int) -> void:
	squares[sq] = p
	hash = compute_hash()
	if _hashes.size() > 0:
		_hashes[_hashes.size() - 1] = hash


func king_sq(color: int) -> int:
	var k := Piece.make(Piece.KING, color)
	for sq in 64:
		if squares[sq] == k:
			return sq
	return -1


# ---------------------------------------------------------------- attacks

func is_attacked(sq: int, by: int) -> bool:
	var f := sq % 8
	# pawns
	var pawn := Piece.make(Piece.PAWN, by)
	if by == Piece.WHITE:
		if sq >= 8:
			if f > 0 and squares[sq - 9] == pawn: return true
			if f < 7 and squares[sq - 7] == pawn: return true
	else:
		if sq < 56:
			if f > 0 and squares[sq + 7] == pawn: return true
			if f < 7 and squares[sq + 9] == pawn: return true
	var kn := Piece.make(Piece.KNIGHT, by)
	for t in KNIGHT_T[sq]:
		if squares[t] == kn: return true
	var kg := Piece.make(Piece.KING, by)
	for t in KING_T[sq]:
		if squares[t] == kg: return true
	var q := Piece.make(Piece.QUEEN, by)
	var rk := Piece.make(Piece.ROOK, by)
	var bs := Piece.make(Piece.BISHOP, by)
	for ray in RAYS_O[sq]:
		for t in ray:
			var p := squares[t]
			if p != 0:
				if p == rk or p == q: return true
				break
	for ray in RAYS_D[sq]:
		for t in ray:
			var p := squares[t]
			if p != 0:
				if p == bs or p == q: return true
				break
	return false


func in_check(color: int) -> bool:
	var k := king_sq(color)
	return k >= 0 and is_attacked(k, 1 - color)


# ---------------------------------------------------------------- move generation

## Pseudo-legal moves for the side to move. opts: pawn_storm (bool).
func pseudo_moves(opts := {}) -> PackedInt32Array:
	var out := PackedInt32Array()
	var us := side
	var them := 1 - us
	var storm: bool = opts.get("pawn_storm", false)
	var fwd := 8 if us == Piece.WHITE else -8
	var start_rank := 1 if us == Piece.WHITE else 6
	var promo_rank := 7 if us == Piece.WHITE else 0
	for sq in 64:
		var p := squares[sq]
		if p == 0 or Piece.color_of(p) != us:
			continue
		var t := Piece.type_of(p)
		match t:
			Piece.PAWN:
				var f := sq % 8
				var one := sq + fwd
				if one >= 0 and one < 64:
					if squares[one] == 0:
						_add_pawn(out, sq, one, 0, promo_rank)
						var two := one + fwd
						if two >= 0 and two < 64 and squares[two] == 0:
							if sq / 8 == start_rank:
								out.append(Move.make(sq, two, Move.DOUBLE))
							elif storm and two / 8 != promo_rank:
								out.append(Move.make(sq, two, Move.STORM))
					for df in [-1, 1]:
						if f + df < 0 or f + df > 7:
							continue
						var cap: int = one + df
						var cp := squares[cap]
						if cp != 0 and Piece.color_of(cp) == them:
							_add_pawn(out, sq, cap, Move.CAPTURE, promo_rank)
						elif cap == ep and cp == 0:
							out.append(Move.make(sq, cap, Move.CAPTURE | Move.EP))
			Piece.KNIGHT:
				for to in KNIGHT_T[sq]:
					_add_step(out, sq, to, them)
			Piece.KING:
				for to in KING_T[sq]:
					_add_step(out, sq, to, them)
				_add_castles(out, sq, us)
			_:
				if t == Piece.ROOK or t == Piece.QUEEN:
					_add_slides(out, sq, RAYS_O[sq], them)
				if t == Piece.BISHOP or t == Piece.QUEEN:
					_add_slides(out, sq, RAYS_D[sq], them)
	return out


func _add_pawn(out: PackedInt32Array, from: int, to: int, flags: int, promo_rank: int) -> void:
	if to / 8 == promo_rank:
		for pr in [Piece.QUEEN, Piece.ROOK, Piece.BISHOP, Piece.KNIGHT]:
			out.append(Move.make(from, to, flags | Move.PROMO, pr))
	else:
		out.append(Move.make(from, to, flags))


func _add_step(out: PackedInt32Array, from: int, to: int, them: int) -> void:
	var cp := squares[to]
	if cp == 0:
		out.append(Move.make(from, to))
	elif Piece.color_of(cp) == them:
		out.append(Move.make(from, to, Move.CAPTURE))


func _add_slides(out: PackedInt32Array, from: int, rays: Array, them: int) -> void:
	for ray in rays:
		for to in ray:
			var cp := squares[to]
			if cp == 0:
				out.append(Move.make(from, to))
			else:
				if Piece.color_of(cp) == them:
					out.append(Move.make(from, to, Move.CAPTURE))
				break


func _add_castles(out: PackedInt32Array, k: int, us: int) -> void:
	var home := 4 if us == Piece.WHITE else 60
	if k != home:
		return
	var them := 1 - us
	var ks := WK if us == Piece.WHITE else BK
	var qs := WQ if us == Piece.WHITE else BQ
	var rook := Piece.make(Piece.ROOK, us)
	if castling & ks and squares[home + 1] == 0 and squares[home + 2] == 0 and squares[home + 3] == rook:
		if not is_attacked(home, them) and not is_attacked(home + 1, them) and not is_attacked(home + 2, them):
			out.append(Move.make(home, home + 2, Move.CASTLE))
	if castling & qs and squares[home - 1] == 0 and squares[home - 2] == 0 and squares[home - 3] == 0 and squares[home - 4] == rook:
		if not is_attacked(home, them) and not is_attacked(home - 1, them) and not is_attacked(home - 2, them):
			out.append(Move.make(home, home - 2, Move.CASTLE))


## Legal moves for the side to move.
## opts: pawn_storm (bool), frozen (Array of piece types that may not move).
func legal_moves(opts := {}) -> Array[int]:
	var out: Array[int] = []
	var frozen: Array = opts.get("frozen", [])
	var us := side
	for m in pseudo_moves(opts):
		if not frozen.is_empty() and Piece.type_of(squares[Move.from_sq(m)]) in frozen:
			continue
		# Card effects can hand the move to the side giving check; kings are never captured.
		if Move.has(m, Move.CAPTURE) and Piece.type_of(squares[Move.to_sq(m)]) == Piece.KING:
			continue
		make_move(m)
		if not in_check(us):
			out.append(m)
		undo_move()
	return out


func find_uci(uci: String, opts := {}) -> int:
	for m in legal_moves(opts):
		if Move.to_uci(m) == uci:
			return m
	return 0


# ---------------------------------------------------------------- make / undo

func make_move(m: int) -> void:
	var from := Move.from_sq(m)
	var to := Move.to_sq(m)
	var p := squares[from]
	var us := side
	var captured := squares[to]
	_undo.append([m, captured, castling, ep, halfmove, fullmove, side, hash])
	var h := hash
	h ^= Z_CASTLE[castling]
	if ep >= 0:
		h ^= Z_EP[ep % 8]
	if Move.has(m, Move.EP):
		var cap_sq := to - 8 if us == Piece.WHITE else to + 8
		captured = squares[cap_sq]
		squares[cap_sq] = 0
		h ^= Z_PIECE[captured][cap_sq]
	elif captured != 0:
		h ^= Z_PIECE[captured][to]
	var placed := p
	if Move.promo(m) != 0:
		placed = Piece.make(Move.promo(m), us)
	h ^= Z_PIECE[p][from]
	h ^= Z_PIECE[placed][to]
	squares[to] = placed
	squares[from] = 0
	if Move.has(m, Move.CASTLE):
		var rf: int
		var rt: int
		if to > from:
			rf = from + 3
			rt = from + 1
		else:
			rf = from - 4
			rt = from - 1
		var rook := squares[rf]
		squares[rt] = rook
		squares[rf] = 0
		h ^= Z_PIECE[rook][rf] ^ Z_PIECE[rook][rt]
	# castling rights
	if Piece.type_of(p) == Piece.KING:
		castling &= ~(WK | WQ) if us == Piece.WHITE else ~(BK | BQ)
	for s in [from, to]:
		match s:
			0: castling &= ~WQ
			7: castling &= ~WK
			56: castling &= ~BQ
			63: castling &= ~BK
	ep = (from + to) / 2 if Move.has(m, Move.DOUBLE) and _ep_capturable(to, 1 - us) else -1
	if Piece.type_of(p) == Piece.PAWN or captured != 0:
		halfmove = 0
	else:
		halfmove += 1
	if us == Piece.BLACK:
		fullmove += 1
	side = 1 - us
	h ^= Z_SIDE
	h ^= Z_CASTLE[castling]
	if ep >= 0:
		h ^= Z_EP[ep % 8]
	hash = h
	_hashes.append(h)


## An en passant square only exists (for hashing/FEN) if an enemy pawn can take.
func _ep_capturable(to: int, them: int) -> bool:
	var pawn := Piece.make(Piece.PAWN, them)
	var f := to % 8
	return (f > 0 and squares[to - 1] == pawn) or (f < 7 and squares[to + 1] == pawn)


func undo_move() -> void:
	var u: Array = _undo.pop_back()
	var m: int = u[0]
	var from := Move.from_sq(m)
	var to := Move.to_sq(m)
	var us: int = u[6]
	var moved := squares[to]
	if Move.promo(m) != 0:
		moved = Piece.make(Piece.PAWN, us)
	squares[from] = moved
	if Move.has(m, Move.EP):
		squares[to] = 0
		var cap_sq := to - 8 if us == Piece.WHITE else to + 8
		squares[cap_sq] = Piece.make(Piece.PAWN, 1 - us)
	else:
		squares[to] = u[1]
	if Move.has(m, Move.CASTLE):
		if to > from:
			squares[from + 3] = squares[from + 1]
			squares[from + 1] = 0
		else:
			squares[from - 4] = squares[from - 1]
			squares[from - 1] = 0
	castling = u[2]
	ep = u[3]
	halfmove = u[4]
	fullmove = u[5]
	side = us
	hash = u[7]
	_hashes.resize(_hashes.size() - 1)


## Piece captured by `m` in the current position (before making it), or 0.
func captured_by(m: int) -> int:
	if Move.has(m, Move.EP):
		return Piece.make(Piece.PAWN, 1 - side)
	return squares[Move.to_sq(m)]


func perft(depth: int) -> int:
	if depth == 0:
		return 1
	var moves := legal_moves()
	if depth == 1:
		return moves.size()
	var n := 0
	for m in moves:
		make_move(m)
		n += perft(depth - 1)
		undo_move()
	return n


# ---------------------------------------------------------------- game end

func repetition_count() -> int:
	var n := 0
	for h in _hashes:
		if h == hash:
			n += 1
	return n


func is_insufficient_material() -> bool:
	var minors: Array = []   # [type, square colour]
	for sq in 64:
		var p := squares[sq]
		if p == 0:
			continue
		var t := Piece.type_of(p)
		if t == Piece.KING:
			continue
		if t == Piece.PAWN or t == Piece.ROOK or t == Piece.QUEEN:
			return false
		minors.append([t, (sq % 8 + sq / 8) % 2])
	if minors.size() <= 1:
		return true
	# only bishops, all on the same square colour
	var col: int = minors[0][1]
	for mn in minors:
		if mn[0] != Piece.BISHOP or mn[1] != col:
			return false
	return true


## Can `color` possibly deliver mate (used for timeout draws)?
func has_mating_material(color: int) -> bool:
	var minors := 0
	for sq in 64:
		var p := squares[sq]
		if p == 0 or Piece.color_of(p) != color:
			continue
		var t := Piece.type_of(p)
		if t == Piece.PAWN or t == Piece.ROOK or t == Piece.QUEEN:
			return true
		if t == Piece.KNIGHT or t == Piece.BISHOP:
			minors += 1
	return minors >= 2


## "checkmate" | "stalemate" | "fifty" | "threefold" | "insufficient" | "ongoing".
## Mate/stalemate use unfiltered legal moves (mode filters never fake a stalemate).
func status() -> String:
	if legal_moves().is_empty():
		return "checkmate" if in_check(side) else "stalemate"
	if is_insufficient_material():
		return "insufficient"
	if halfmove >= 100:
		return "fifty"
	if repetition_count() >= 3:
		return "threefold"
	return "ongoing"


# ---------------------------------------------------------------- notation

## SAN for legal move `m` in the current position (call before making it).
func san(m: int, opts := {}) -> String:
	var from := Move.from_sq(m)
	var to := Move.to_sq(m)
	var p := squares[from]
	var t := Piece.type_of(p)
	var s := ""
	if Move.has(m, Move.CASTLE):
		s = "O-O" if to > from else "O-O-O"
	elif t == Piece.PAWN:
		if Move.has(m, Move.CAPTURE):
			s = Move.FILES[from % 8] + "x"
		s += Move.sq_name(to)
		if Move.promo(m) != 0:
			s += "=" + Piece.LETTERS[Move.promo(m)].to_upper()
	else:
		s = Piece.LETTERS[t].to_upper()
		var same_file := false
		var same_rank := false
		var ambiguous := false
		for o in legal_moves(opts):
			if o == m or Move.to_sq(o) != to or Move.from_sq(o) == from:
				continue
			if squares[Move.from_sq(o)] != p:
				continue
			ambiguous = true
			if Move.from_sq(o) % 8 == from % 8:
				same_file = true
			if Move.from_sq(o) / 8 == from / 8:
				same_rank = true
		if ambiguous:
			if not same_file:
				s += Move.FILES[from % 8]
			elif not same_rank:
				s += str(from / 8 + 1)
			else:
				s += Move.sq_name(from)
		if Move.has(m, Move.CAPTURE):
			s += "x"
		s += Move.sq_name(to)
	make_move(m)
	if in_check(side):
		s += "#" if legal_moves().is_empty() else "+"
	undo_move()
	return s
