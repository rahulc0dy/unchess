class_name Move
extends RefCounted
## A move is an int: from | to << 6 | promo << 12 | flags << 16. 0 = "no move".

const CAPTURE := 1
const EP := 2
const CASTLE := 4
const DOUBLE := 8
const PROMO := 16
const STORM := 32

const FILES := "abcdefgh"


static func make(from: int, to: int, flags := 0, promo := 0) -> int:
	return from | (to << 6) | (promo << 12) | (flags << 16)


static func from_sq(m: int) -> int:
	return m & 63


static func to_sq(m: int) -> int:
	return (m >> 6) & 63


static func promo(m: int) -> int:
	return (m >> 12) & 15


static func flags(m: int) -> int:
	return m >> 16


static func has(m: int, flag: int) -> bool:
	return (m >> 16) & flag != 0


static func sq_name(sq: int) -> String:
	return FILES[sq % 8] + str(sq / 8 + 1)


static func sq_from_name(s: String) -> int:
	if s.length() != 2:
		return -1
	var f := FILES.find(s[0])
	var r := s.unicode_at(1) - 49
	if f < 0 or r < 0 or r > 7:
		return -1
	return r * 8 + f


static func to_uci(m: int) -> String:
	if m == 0:
		return ""
	var s := sq_name(from_sq(m)) + sq_name(to_sq(m))
	if promo(m) != 0:
		s += Piece.LETTERS[promo(m)]
	return s
