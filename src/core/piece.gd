class_name Piece
extends RefCounted
## Piece encoding: type | (color << 3). 0 = empty square.

const NONE := 0
const PAWN := 1
const KNIGHT := 2
const BISHOP := 3
const ROOK := 4
const QUEEN := 5
const KING := 6

const WHITE := 0
const BLACK := 1

const VALUE := {1: 100, 2: 320, 3: 330, 4: 500, 5: 900, 6: 0}
const NAMES := {1: "Pawn", 2: "Knight", 3: "Bishop", 4: "Rook", 5: "Queen", 6: "King"}
const LETTERS := {1: "p", 2: "n", 3: "b", 4: "r", 5: "q", 6: "k"}
## Filled glyphs for both colours; the view tints them.
const GLYPHS := {1: "♟", 2: "♞", 3: "♝", 4: "♜", 5: "♛", 6: "♚"}


static func make(type: int, color: int) -> int:
	return type | (color << 3)


static func type_of(p: int) -> int:
	return p & 7


static func color_of(p: int) -> int:
	return (p >> 3) & 1


static func glyph(p: int) -> String:
	return GLYPHS.get(type_of(p), "")


static func letter_to_type(c: String) -> int:
	for k in LETTERS:
		if LETTERS[k] == c.to_lower():
			return k
	return NONE


static func to_fen_char(p: int) -> String:
	var c: String = LETTERS[type_of(p)]
	return c.to_upper() if color_of(p) == WHITE else c
