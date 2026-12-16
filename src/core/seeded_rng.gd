class_name SeededRng
extends RefCounted
## Portable xorshift32. The exact algorithm is part of the online contract:
## a server (Godot headless or a Go port) must reproduce dice and decks.
##   x ^= x << 13; x ^= x >> 17; x ^= x << 5   (all mod 2^32)

const MASK := 0xFFFFFFFF

var state: int


func _init(seed: int = 0) -> void:
	state = seed & MASK
	if state == 0:
		state = 2463534242


func next_u32() -> int:
	var x := state
	x ^= (x << 13) & MASK
	x ^= x >> 17
	x ^= (x << 5) & MASK
	state = x
	return x


## Inclusive range.
func range_int(lo: int, hi: int) -> int:
	return lo + next_u32() % (hi - lo + 1)


func shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := range_int(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
