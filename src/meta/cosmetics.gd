class_name Cosmetics
extends RefCounted
## Cosmetic catalogue. Board colours: light/dark squares. Piece skins recolour the
## Chessnut SVGs: white/black = body fill, *_outline = lines and inner details.
## Gem items are listed but "coming soon" (no real-money purchases in v1).

const DEFAULTS := {"board": "board_classic", "pieces": "pieces_classic", "frame": "frame_none"}

const ITEMS := [
	# ---- boards (500 coins)
	{"id": "board_classic", "type": "board", "name": "Classic", "cost_coins": 0, "cost_gems": 0, "colors": {"light": "#e9eddf", "dark": "#7c9f6a"}},
	{"id": "board_walnut", "type": "board", "name": "Walnut", "cost_coins": 500, "cost_gems": 0, "colors": {"light": "#d9b38c", "dark": "#7a4e2d"}},
	{"id": "board_ocean", "type": "board", "name": "Ocean", "cost_coins": 500, "cost_gems": 0, "colors": {"light": "#dbe9f4", "dark": "#4f7fa8"}},
	{"id": "board_forest", "type": "board", "name": "Tournament", "cost_coins": 500, "cost_gems": 0, "colors": {"light": "#f0d9b5", "dark": "#b58863"}},
	{"id": "board_marble", "type": "board", "name": "Marble", "cost_coins": 500, "cost_gems": 0, "colors": {"light": "#f0f0f0", "dark": "#9a9aa6"}},
	{"id": "board_midnight", "type": "board", "name": "Midnight", "cost_coins": 500, "cost_gems": 0, "colors": {"light": "#5d6a86", "dark": "#2b3247"}},
	# ---- boards earned by levels / quests
	{"id": "board_ember", "type": "board", "name": "Ember", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 5", "colors": {"light": "#f6d7b0", "dark": "#c0582f"}},
	{"id": "board_frost", "type": "board", "name": "Frost", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 15", "colors": {"light": "#eef8ff", "dark": "#88b8d8"}},
	{"id": "board_royal", "type": "board", "name": "Royal", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 30", "colors": {"light": "#e9dcf5", "dark": "#6a3f8f"}},
	{"id": "board_sunset", "type": "board", "name": "Sunset", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 40", "colors": {"light": "#ffe3c2", "dark": "#d9665b"}},
	{"id": "board_dice", "type": "board", "name": "High Roller", "cost_coins": -1, "cost_gems": 0, "unlock": "Fortune Favors the Bold", "colors": {"light": "#f4f1e6", "dark": "#2f7d4f"}},
	{"id": "board_animated", "type": "board", "name": "Aurora (Legend)", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 100", "colors": {"light": "#c8f7e8", "dark": "#3a6fa0"}},
	# ---- piece skins (1500 coins)
	{"id": "pieces_classic", "type": "pieces", "name": "Classic", "cost_coins": 0, "cost_gems": 0, "colors": {"white": "#ffffff", "black": "#000000", "white_outline": "#000000", "black_outline": "#f2f2f2"}},
	{"id": "pieces_ruby", "type": "pieces", "name": "Ruby", "cost_coins": 1500, "cost_gems": 0, "colors": {"white": "#ffe0e0", "black": "#9b1c2c", "white_outline": "#5a0d18", "black_outline": "#ffb0b8"}},
	{"id": "pieces_emerald", "type": "pieces", "name": "Emerald", "cost_coins": 1500, "cost_gems": 0, "colors": {"white": "#e2ffe9", "black": "#14683a", "white_outline": "#0a3a20", "black_outline": "#a8f0c0"}},
	{"id": "pieces_sapphire", "type": "pieces", "name": "Sapphire", "cost_coins": 1500, "cost_gems": 0, "colors": {"white": "#e3ecff", "black": "#1d3f8f", "white_outline": "#0d1f4a", "black_outline": "#b0c8ff"}},
	{"id": "pieces_obsidian", "type": "pieces", "name": "Obsidian", "cost_coins": 1500, "cost_gems": 0, "colors": {"white": "#d8d8e0", "black": "#0b0b10", "white_outline": "#40404a", "black_outline": "#8a7cff"}},
	{"id": "pieces_crystal", "type": "pieces", "name": "Crystal", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 10", "colors": {"white": "#f0fbff", "black": "#4a6f8a", "white_outline": "#6ab0d8", "black_outline": "#d0f0ff"}},
	{"id": "pieces_gold", "type": "pieces", "name": "Gilded", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 20", "colors": {"white": "#fff3c4", "black": "#6b4e12", "white_outline": "#a07a10", "black_outline": "#f2c744"}},
	{"id": "pieces_shadow", "type": "pieces", "name": "Shadow", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 35", "colors": {"white": "#c8c8c8", "black": "#141414", "white_outline": "#000000", "black_outline": "#ff4040"}},
	{"id": "pieces_ivory", "type": "pieces", "name": "Ivory & Ebony", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 45", "colors": {"white": "#fffbea", "black": "#2a1f14", "white_outline": "#7a6a50", "black_outline": "#c8b890"}},
	{"id": "pieces_jester", "type": "pieces", "name": "Jester", "cost_coins": -1, "cost_gems": 0, "unlock": "The Trickster", "colors": {"white": "#ffd84a", "black": "#7d2fb0", "white_outline": "#b02f6a", "black_outline": "#4affc8"}},
	{"id": "pieces_prestige", "type": "pieces", "name": "Prestige", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 50", "colors": {"white": "#ffffff", "black": "#3a0a5a", "white_outline": "#f2c744", "black_outline": "#f2c744"}},
	# ---- avatar frames (800 coins)
	{"id": "frame_none", "type": "frame", "name": "None", "cost_coins": 0, "cost_gems": 0, "colors": {"frame": "#00000000"}},
	{"id": "frame_bronze", "type": "frame", "name": "Bronze Ring", "cost_coins": 800, "cost_gems": 0, "colors": {"frame": "#cd7f32"}},
	{"id": "frame_silver", "type": "frame", "name": "Silver Ring", "cost_coins": 800, "cost_gems": 0, "colors": {"frame": "#d9dde2"}},
	{"id": "frame_gold", "type": "frame", "name": "Gold Ring", "cost_coins": 800, "cost_gems": 0, "colors": {"frame": "#f2c744"}},
	{"id": "frame_champion", "type": "frame", "name": "Champion", "cost_coins": -1, "cost_gems": 0, "unlock": "Level 25", "colors": {"frame": "#ff6b6b"}},
	{"id": "frame_grandmaster", "type": "frame", "name": "Grand Master", "cost_coins": -1, "cost_gems": 0, "unlock": "The Grand Tournament", "colors": {"frame": "#c07cff"}},
	# ---- premium (gems) — coming soon
	{"id": "gem_pieces_dragon", "type": "pieces", "name": "Dragonscale (animated)", "cost_coins": -1, "cost_gems": 400, "coming_soon": true, "colors": {"white": "#ffe9d0", "black": "#8a1d00", "white_outline": "#ff7a00", "black_outline": "#ffcc66"}},
	{"id": "gem_board_galaxy", "type": "board", "name": "Galaxy", "cost_coins": -1, "cost_gems": 250, "coming_soon": true, "colors": {"light": "#4b3a78", "dark": "#1b1236"}},
	{"id": "gem_emote_pack", "type": "emote", "name": "Emote Pack", "cost_coins": -1, "cost_gems": 150, "coming_soon": true, "colors": {}},
	{"id": "season_pass", "type": "pass", "name": "Season Pass: The Ice Kingdom", "cost_coins": -1, "cost_gems": 950, "coming_soon": true, "colors": {}},
]

## Cosmetic unlocked at every 5th level (plan: "Level 5, 10, 15...").
const LEVEL_TRACK := {
	5: "board_ember", 10: "pieces_crystal", 15: "board_frost", 20: "pieces_gold",
	30: "board_royal", 35: "pieces_shadow", 40: "board_sunset", 45: "pieces_ivory",
}


static func find(id: String) -> Dictionary:
	for it in ITEMS:
		if it.id == id:
			return it
	return {}


static func of_type(type: String) -> Array:
	return ITEMS.filter(func(it): return it.type == type)


static func colors(id: String, fallback_type := "board") -> Dictionary:
	var it := find(id)
	if it.is_empty():
		it = find(DEFAULTS.get(fallback_type, "board_classic"))
	var out := {}
	for k in it.colors:
		out[k] = Color(it.colors[k])
	return out
