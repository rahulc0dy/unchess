class_name Economy
extends RefCounted
## Numbers from the plan note's economy and progression sections.

const REWARDS := {
	"bullet": {"coins": 10, "xp": 20},
	"blitz": {"coins": 20, "xp": 35},
	"rapid": {"coins": 35, "xp": 60},
	"classical": {"coins": 60, "xp": 100},
	"untimed": {"coins": 35, "xp": 60},   # same as rapid: no clock, but games run long
}
const LOSS_FACTOR := 0.3
const DRAW_FACTOR := 0.5
const QUICK_MATE_XP := 20
const QUICK_MATE_MOVES := 15
const DAILY_LOGIN := 15
const REROLL_COST := 50
const FREE_REROLLS := 1
const DAILY_QUEST_XP := 50
const WEEKLY_QUEST_XP := 150
const SIDE_QUEST_XP := 75
const LEVEL_CURVE_BASE := 100.0
const LEVEL_CURVE_EXP := 1.4

## Fixed unlocks by level (cosmetic track every 5 levels is added from Cosmetics.LEVEL_TRACK).
const LEVEL_UNLOCKS := {
	10: ["mode_uno"],
	15: ["mode_dice"],
	25: ["frame_champion"],
	50: ["pieces_prestige"],
	100: ["title_legend", "board_animated"],
}


## outcome: "win" | "loss" | "draw"
static func game_reward(category: String, outcome: String, quick_mate: bool) -> Dictionary:
	var base: Dictionary = REWARDS.get(category, REWARDS.blitz)
	var f := 1.0
	if outcome == "loss":
		f = LOSS_FACTOR
	elif outcome == "draw":
		f = DRAW_FACTOR
	var xp := int(round(base.xp * f))
	if quick_mate and outcome == "win":
		xp += QUICK_MATE_XP
	return {"coins": int(round(base.coins * f)), "xp": xp}


static func xp_to_next(level: int) -> int:
	return int(round(LEVEL_CURVE_BASE * pow(level, LEVEL_CURVE_EXP)))


## Adds `gained` XP. Returns {level, xp (into the level), level_ups: [new levels]}.
static func apply_xp(level: int, xp: int, gained: int) -> Dictionary:
	var ups: Array = []
	xp += gained
	while xp >= xp_to_next(level):
		xp -= xp_to_next(level)
		level += 1
		ups.append(level)
	return {"level": level, "xp": xp, "level_ups": ups}


static func levelup_coins(level: int) -> int:
	return 50 * level


## Unlock ids granted on reaching `level` (modes, cosmetics, titles).
static func unlocks_for(level: int) -> Array:
	var out: Array = LEVEL_UNLOCKS.get(level, []).duplicate()
	if Cosmetics.LEVEL_TRACK.has(level):
		out.append(Cosmetics.LEVEL_TRACK[level])
	return out


static func mode_unlock_level(mode: String) -> int:
	match mode:
		"uno": return 10
		"dice": return 15
	return 1
