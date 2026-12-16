class_name TimeControls
extends RefCounted

## id -> {label, category, base (s), inc (s)}. A base of 0 means no clock at all.
const ALL := {
	"untimed": {"label": "No clock", "category": "untimed", "base": 0, "inc": 0},
	"bullet_1_0": {"label": "Bullet 1+0", "category": "bullet", "base": 60, "inc": 0},
	"bullet_2_1": {"label": "Bullet 2+1", "category": "bullet", "base": 120, "inc": 1},
	"blitz_3_0": {"label": "Blitz 3+0", "category": "blitz", "base": 180, "inc": 0},
	"blitz_5_0": {"label": "Blitz 5+0", "category": "blitz", "base": 300, "inc": 0},
	"rapid_10_0": {"label": "Rapid 10+0", "category": "rapid", "base": 600, "inc": 0},
	"rapid_15_10": {"label": "Rapid 15+10", "category": "rapid", "base": 900, "inc": 10},
	"classical_30_0": {"label": "Classical 30+0", "category": "classical", "base": 1800, "inc": 0},
}
const ORDER := ["untimed", "bullet_1_0", "bullet_2_1", "blitz_3_0", "blitz_5_0", "rapid_10_0", "rapid_15_10", "classical_30_0"]


static func is_timed(id: String) -> bool:
	return int(ALL.get(id, ALL["blitz_5_0"]).base) > 0


static func category(id: String) -> String:
	return ALL.get(id, ALL["blitz_5_0"]).category
