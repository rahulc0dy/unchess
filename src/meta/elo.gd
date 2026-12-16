class_name Elo
extends RefCounted

const START := 1000
const K := 32
const AI_RATING := {1: 800, 2: 1200, 3: 1600}

## [name, min rating], ascending.
const TIERS := [
	["Wooden", 0], ["Stone", 600], ["Iron", 900], ["Bronze", 1100], ["Silver", 1300],
	["Gold", 1500], ["Platinum", 1700], ["Diamond", 1900], ["Master", 2100], ["Grandmaster", 2300],
]
const TIER_COLORS := {
	"Wooden": Color("#8f6236"), "Stone": Color("#757c82"), "Iron": Color("#56636e"), "Bronze": Color("#b0672a"),
	"Silver": Color("#7f8b97"), "Gold": Color("#b88a00"), "Platinum": Color("#23897c"), "Diamond": Color("#2f6fd0"),
	"Master": Color("#7f48c7"), "Grandmaster": Color("#c93b3b"),
}


static func expected(a: int, b: int) -> float:
	return 1.0 / (1.0 + pow(10.0, (b - a) / 400.0))


## score: 1 win, 0.5 draw, 0 loss.
static func update(r: int, opp: int, score: float, k := K) -> int:
	return int(round(r + k * (score - expected(r, opp))))


static func tier(r: int) -> String:
	var name: String = TIERS[0][0]
	for t in TIERS:
		if r >= t[1]:
			name = t[0]
	return name
