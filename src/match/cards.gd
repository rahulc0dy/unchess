class_name Cards
extends RefCounted
## Uno Chess card catalogue and deck building.

const SKIP := 0
const REVERSE := 1
const PLUS2 := 2
const PLUS4 := 3
const SHIELD := 4
const FREEZE := 5
const PAWN_STORM := 6
const WILD_PROMOTE := 7
const TIME_STEAL := 8
const FOG := 9
const MIRROR := 10

const ALL := [SKIP, REVERSE, PLUS2, PLUS4, SHIELD, FREEZE, PAWN_STORM, WILD_PROMOTE, TIME_STEAL, FOG, MIRROR]

const NAMES := {
	SKIP: "Skip", REVERSE: "Reverse", PLUS2: "+2 Moves", PLUS4: "+4 Moves", SHIELD: "Shield",
	FREEZE: "Piece Freeze", PAWN_STORM: "Pawn Storm", WILD_PROMOTE: "Wild Promote",
	TIME_STEAL: "Time Steal", FOG: "Fog of War", MIRROR: "Mirror",
}

const DESCRIPTIONS := {
	SKIP: "Opponent loses their next turn (cancelled if your move gives check).",
	REVERSE: "Swap sides: each player controls the other colour for 3 turns.",
	PLUS2: "Your opponent must make 2 moves in a row on their next turn.",
	PLUS4: "Your opponent must make 4 moves in a row on their next turn. Very rare.",
	SHIELD: "Negate the next card your opponent plays against you.",
	FREEZE: "Pick a piece type (not the king): your opponent can't move it for 2 turns.",
	PAWN_STORM: "This turn any of your pawns may move 2 squares forward.",
	WILD_PROMOTE: "Promote any of your pawns to any piece. This is your move.",
	TIME_STEAL: "Steal 30 seconds from your opponent's clock.",
	FOG: "Your opponent can't see your pieces during their next turn.",
	MIRROR: "Your matching piece copies your opponent's next move, mirrored.",
}

## Copies per 100-card deck.
const WEIGHTS := {
	SKIP: 12, REVERSE: 8, PLUS2: 10, PLUS4: 3, SHIELD: 12, FREEZE: 10,
	PAWN_STORM: 10, WILD_PROMOTE: 7, TIME_STEAL: 10, FOG: 9, MIRROR: 9,
}

## Cards aimed at the opponent (a Shield cancels these).
const HOSTILE := [SKIP, REVERSE, PLUS2, PLUS4, FREEZE, TIME_STEAL, FOG, MIRROR]

## The plan note says +2/+4 make the *opponent* move several times. Extra moves
## are usually an advantage in chess, so this switch lets +N target yourself.
const PLUS_TARGETS_OPPONENT := true

const COLORS := {
	SKIP: Color("#e05555"), REVERSE: Color("#e0a030"), PLUS2: Color("#4a8fe0"), PLUS4: Color("#2a5fb0"),
	SHIELD: Color("#3fbf8f"), FREEZE: Color("#7fd0f0"), PAWN_STORM: Color("#c0c040"),
	WILD_PROMOTE: Color("#b060e0"), TIME_STEAL: Color("#e07fb0"), FOG: Color("#808890"), MIRROR: Color("#50c0c0"),
}


## `without`: cards left out (Time Steal in games with no clock). They are removed
## after the shuffle so the rng is used the same way whatever is left out.
static func build_deck(rng: SeededRng, without: Array = []) -> Array[int]:
	var deck: Array[int] = []
	for c in ALL:
		for i in WEIGHTS[c]:
			deck.append(c)
	rng.shuffle(deck)
	if without.is_empty():
		return deck
	var kept: Array[int] = []
	for c in deck:
		if not without.has(c):
			kept.append(c)
	return kept
