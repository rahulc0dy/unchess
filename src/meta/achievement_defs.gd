class_name AchievementDefs
extends RefCounted
## Achievements from the plan note. check() looks at lifetime counters
## (already updated with this game) and the game result.

const TIER_XP := {"Bronze": 10, "Silver": 25, "Gold": 50, "Platinum": 100}
const TIER_COLORS := {"Bronze": Color("#b0672a"), "Silver": Color("#7f8b97"), "Gold": Color("#b88a00"), "Platinum": Color("#23897c")}

const ALL := [
	# Standard
	{"id": "first_blood", "category": "Standard", "name": "First Blood", "text": "Win your first game", "coins": 50, "tier": "Bronze"},
	{"id": "on_a_roll", "category": "Standard", "name": "On a Roll", "text": "Win 3 games in a row", "coins": 75, "tier": "Bronze"},
	{"id": "century", "category": "Standard", "name": "Century", "text": "Win 100 games", "coins": 300, "tier": "Silver"},
	{"id": "millennium", "category": "Standard", "name": "Millennium", "text": "Win 1,000 games", "coins": 1000, "tier": "Gold"},
	{"id": "speed_demon", "category": "Standard", "name": "Speed Demon", "text": "Win a Bullet game using under 45 seconds", "coins": 100, "tier": "Silver"},
	{"id": "immortal", "category": "Standard", "name": "The Immortal", "text": "Win without losing a single piece", "coins": 200, "tier": "Gold"},
	{"id": "pawn_power", "category": "Standard", "name": "Pawn Power", "text": "Promote 3 pawns in one game", "coins": 150, "tier": "Silver"},
	{"id": "comeback_king", "category": "Standard", "name": "Comeback King", "text": "Win after being down to your king and one piece", "coins": 250, "tier": "Gold"},
	{"id": "endgame_maestro", "category": "Standard", "name": "Endgame Maestro", "text": "Win 50 endgames (both sides under 5 pieces)", "coins": 200, "tier": "Silver"},
	{"id": "mate_collection", "category": "Standard", "name": "Checkmate Collection", "text": "Deliver checkmate with a pawn, knight, bishop, rook and queen", "coins": 400, "tier": "Gold"},
	# Uno
	{"id": "uno_draw", "category": "Uno Chess", "name": "Draw!", "text": "Play your first Uno Chess game", "coins": 30, "tier": "Bronze"},
	{"id": "card_shark", "category": "Uno Chess", "name": "Card Shark", "text": "Play 50 cards total", "coins": 100, "tier": "Silver"},
	{"id": "wild_thing", "category": "Uno Chess", "name": "Wild Thing", "text": "Win with a Wild Promote card as the final move", "coins": 200, "tier": "Gold"},
	{"id": "hand_full", "category": "Uno Chess", "name": "Hand Full", "text": "Reach 7 cards and still win", "coins": 150, "tier": "Silver"},
	{"id": "no_cards", "category": "Uno Chess", "name": "No Cards Needed", "text": "Win an Uno Chess game without playing a card", "coins": 300, "tier": "Gold"},
	# Dice
	{"id": "lucky_roll", "category": "Dice Chess", "name": "Lucky Roll", "text": "Win a game where Die 2 rolled King 3 times", "coins": 150, "tier": "Silver"},
	{"id": "triple_threat", "category": "Dice Chess", "name": "Triple Threat", "text": "Checkmate with a 3-move turn", "coins": 400, "tier": "Gold"},
	{"id": "snake_eyes", "category": "Dice Chess", "name": "Snake Eyes", "text": "Roll the lowest roll 3 turns in a row and still win", "coins": 250, "tier": "Gold"},
	{"id": "blessed", "category": "Dice Chess", "name": "Blessed", "text": "Roll a free choice (6) 5 times in one game", "coins": 100, "tier": "Bronze"},
	# Social / general
	{"id": "early_bird", "category": "General", "name": "Early Bird", "text": "Log in 7 days in a row", "coins": 100, "tier": "Bronze"},
	{"id": "dedicated", "category": "General", "name": "Dedicated", "text": "Log in 30 days in a row", "coins": 400, "tier": "Silver"},
	{"id": "all_rounder", "category": "General", "name": "All-Rounder", "text": "Win a game in every mode", "coins": 300, "tier": "Silver"},
	{"id": "quest_grinder", "category": "General", "name": "Quest Grinder", "text": "Complete 100 quests", "coins": 500, "tier": "Gold"},
	{"id": "prestige", "category": "General", "name": "Prestige", "text": "Reach Level 50", "coins": 2000, "tier": "Platinum", "title": "Prestige"},
]


static func find(id: String) -> Dictionary:
	for a in ALL:
		if a.id == id:
			return a
	return {}


static func xp_for(def: Dictionary) -> int:
	return TIER_XP.get(def.tier, 10)


static func blank_lifetime() -> Dictionary:
	return {
		"games": 0, "wins": 0, "losses": 0, "draws": 0, "win_streak": 0, "best_streak": 0,
		"games_by_mode": {"standard": 0, "uno": 0, "dice": 0}, "wins_by_mode": {"standard": 0, "uno": 0, "dice": 0},
		"endgame_wins": 0, "mate_pieces": [], "cards_played": 0, "captures": 0, "promotions": 0,
		"quests_completed": 0, "login_streak": 0, "level": 1,
	}


## `r` may be {} when checking outside a game (login, level-up, quests).
static func check(def: Dictionary, life: Dictionary, r: Dictionary) -> bool:
	var in_game := not r.is_empty()
	var win: bool = in_game and r.outcome == "win"
	var s: Dictionary = r.get("stats", {})
	match def.id:
		"first_blood": return int(life.wins) >= 1
		"on_a_roll": return int(life.best_streak) >= 3
		"century": return int(life.wins) >= 100
		"millennium": return int(life.wins) >= 1000
		"speed_demon": return win and r.category == "bullet" and int(r.time_used_ms) < 45000
		"immortal": return win and int(s.pieces_lost) == 0
		"pawn_power": return in_game and int(s.promotions) >= 3
		"comeback_king": return win and r.comeback
		"endgame_maestro": return int(life.endgame_wins) >= 50
		"mate_collection":
			for ty in [Piece.PAWN, Piece.KNIGHT, Piece.BISHOP, Piece.ROOK, Piece.QUEEN]:
				if not (ty in life.mate_pieces or float(ty) in life.mate_pieces):
					return false
			return true
		"uno_draw": return int(life.games_by_mode.get("uno", 0)) >= 1
		"card_shark": return int(life.cards_played) >= 50
		"wild_thing": return win and r.mode == "uno" and int(r.final_card) == Cards.WILD_PROMOTE
		"hand_full": return win and r.mode == "uno" and int(s.max_hand) >= 7
		"no_cards": return win and r.mode == "uno" and int(s.cards_played) == 0
		"lucky_roll": return win and r.mode == "dice" and int(s.dice_king_rolls) >= 3
		"triple_threat": return win and r.mode == "dice" and s.triple_mate
		"snake_eyes": return win and r.mode == "dice" and int(s.snake_streak_max) >= 3
		"blessed": return in_game and r.mode == "dice" and int(s.dice_free_rolls) >= 5
		"early_bird": return int(life.login_streak) >= 7
		"dedicated": return int(life.login_streak) >= 30
		"all_rounder":
			for m in ["standard", "uno", "dice"]:
				if int(life.wins_by_mode.get(m, 0)) < 1:
					return false
			return true
		"quest_grinder": return int(life.quests_completed) >= 100
		"prestige": return int(life.level) >= 50
	return false
