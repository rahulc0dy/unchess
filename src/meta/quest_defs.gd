class_name QuestDefs
extends RefCounted
## Quest data from the plan note, plus the progress rules for each metric.
## A quest instance is a Dictionary {id, progress, ...metric state}.

const DAILY := [
	{"id": "d_win1", "text": "Win 1 game (any mode)", "coins": 30, "metric": "wins", "target": 1},
	{"id": "d_play3", "text": "Play 3 games (any mode)", "coins": 25, "metric": "games", "target": 3},
	{"id": "d_capture10", "text": "Capture 10 pieces across any games", "coins": 35, "metric": "captures", "target": 10},
	{"id": "d_win_blitz", "text": "Win a Blitz game", "coins": 40, "metric": "wins_category", "arg": "blitz", "target": 1},
	{"id": "d_mate20", "text": "Checkmate your opponent in under 20 moves", "coins": 50, "metric": "quick_mate_20", "target": 1},
	{"id": "d_keep_queen", "text": "Win without losing your queen", "coins": 45, "metric": "win_keep_queen", "target": 1},
	{"id": "d_play_uno", "text": "Play an Uno Chess game", "coins": 30, "metric": "games_mode", "arg": "uno", "target": 1},
	{"id": "d_cards5", "text": "Play 5 cards in Uno Chess", "coins": 40, "metric": "cards_played", "target": 5},
	{"id": "d_win_dice", "text": "Win a Dice Chess game", "coins": 50, "metric": "wins_mode", "arg": "dice", "target": 1},
	{"id": "d_promote", "text": "Promote a pawn", "coins": 35, "metric": "promotions", "target": 1},
	{"id": "d_captures3", "text": "Make 3 captures in one game", "coins": 25, "metric": "captures_in_game_3", "target": 1},
	{"id": "d_castle3", "text": "Castle in 3 consecutive games", "coins": 40, "metric": "castle_streak", "target": 3},
]

## Modes a quest can only be completed in ([] = any mode).
static func modes_needed(def: Dictionary) -> Array:
	match def.get("metric", ""):
		"games_mode", "wins_mode":
			return [def.arg]
		"cards_played":
			return ["uno"]
		"modes_won":
			return ["uno", "dice"]
	return []


const WEEKLY := [
	{"id": "w_grind", "text": "The Grind: win 10 games this week", "coins": 200, "metric": "wins", "target": 10},
	{"id": "w_explorer", "text": "Mode Explorer: win once in each of the 3 modes", "coins": 250, "metric": "modes_won", "target": 3},
	{"id": "w_blitz", "text": "Blitz Master: win 5 Blitz games", "coins": 175, "metric": "wins_category", "arg": "blitz", "target": 5},
	{"id": "w_cards", "text": "Card Commander: play 30 cards in Uno Chess", "coins": 200, "metric": "cards_played", "target": 30},
	{"id": "w_dice", "text": "Dice Lord: win 5 Dice Chess games", "coins": 225, "metric": "wins_mode", "arg": "dice", "target": 5},
	{"id": "w_streak", "text": "Streak Week: win 3 games in a row, twice", "coins": 300, "metric": "win_streak_pairs", "target": 2},
	{"id": "w_hunter", "text": "Piece Hunter: capture every piece type at least once", "coins": 150, "metric": "capture_types_all", "target": 5},
	{"id": "w_promoter", "text": "The Promoter: promote 5 pawns across any games", "coins": 175, "metric": "promotions", "target": 5},
]

const CHAINS := [
	{"id": "pawns_journey", "name": "The Pawn's Journey", "unlock_level": 1, "mode": "",
		"blurb": "A humble pawn dreams of becoming a queen.",
		"steps": [
			{"text": "Take your first step: play your first game", "coins": 50, "metric": "games", "target": 1, "reward_extra": "badge_pawn"},
			{"text": "Learn to fight: capture 5 pieces with pawns", "coins": 75, "metric": "pawn_captures", "target": 5},
			{"text": "Halfway there: get a pawn to your 4th rank and keep it alive", "coins": 100, "metric": "pawn_rank4", "target": 1},
			{"text": "The Sacrifice: win a game where you gave up your queen", "coins": 150, "metric": "queen_sac_win", "target": 1},
			{"text": "Coronation: promote a pawn to a queen and win", "coins": 300, "metric": "promote_queen_win", "target": 1, "reward_extra": "title_queens_pawn"},
		]},
	{"id": "grand_tournament", "name": "The Grand Tournament", "unlock_level": 10, "mode": "",
		"blurb": "Enter the fictional championship and fight for the crown.",
		"steps": [
			{"text": "Qualify: win 5 ranked games", "coins": 100, "metric": "wins", "target": 5},
			{"text": "Round of 16: win 3 Blitz games in a row", "coins": 150, "metric": "blitz_win_streak", "target": 3},
			{"text": "Quarter Finals: win a Rapid game in under 8 minutes", "coins": 200, "metric": "rapid_win_under_8min", "target": 1},
			{"text": "Semi Finals: win without losing your queen", "coins": 250, "metric": "win_keep_queen", "target": 1},
			{"text": "The Championship: win a Classical game", "coins": 500, "metric": "wins_category", "arg": "classical", "target": 1, "reward_extra": "frame_grandmaster"},
		]},
	{"id": "trickster", "name": "The Trickster", "unlock_level": 10, "mode": "uno",
		"blurb": "A card sharp shows you the tricks of Uno Chess.",
		"steps": [
			{"text": "Deal me in: play 10 Uno Chess games", "coins": 100, "metric": "games_mode", "arg": "uno", "target": 10},
			{"text": "The Hustler: win 5 Uno Chess games", "coins": 150, "metric": "wins_mode", "arg": "uno", "target": 5},
			{"text": "Card Master: play every card type at least once", "coins": 200, "metric": "card_types_all", "target": 11},
			{"text": "The Fog: win with Fog of War played on your final turn", "coins": 300, "metric": "fog_final_win", "target": 1},
			{"text": "Wild Card: win 3 Uno Chess games in a row", "coins": 500, "metric": "uno_win_streak", "target": 3, "reward_extra": "pieces_jester"},
		]},
	{"id": "fortune", "name": "Fortune Favors the Bold", "unlock_level": 15, "mode": "dice",
		"blurb": "Trust the dice and embrace the chaos.",
		"steps": [
			{"text": "Roll the dice: play 10 Dice Chess games", "coins": 100, "metric": "games_mode", "arg": "dice", "target": 10},
			{"text": "Against the odds: win a game where Die 2 rolled King more than 3 times", "coins": 200, "metric": "dice_king_rolls_win", "target": 1},
			{"text": "Triple threat: make a 3-move turn", "coins": 150, "metric": "triple_turn", "target": 1},
			{"text": "The gambler: win 10 Dice Chess games", "coins": 300, "metric": "wins_mode", "arg": "dice", "target": 10},
			{"text": "Chaos reigns: win a Dice game where every turn had 2+ moves", "coins": 600, "metric": "all_multi_win", "target": 1, "reward_extra": "board_dice"},
		]},
]


static func find(id: String) -> Dictionary:
	for q in DAILY + WEEKLY:
		if q.id == id:
			return q
	return {}


static func chain(id: String) -> Dictionary:
	for c in CHAINS:
		if c.id == id:
			return c
	return {}


## Update quest instance `q` (mutated: q.progress and metric state) with one game result.
static func advance(def: Dictionary, r: Dictionary, q: Dictionary) -> void:
	var s: Dictionary = r.stats
	var win: bool = r.outcome == "win"
	var arg: String = def.get("arg", "")
	var p: int = int(q.get("progress", 0))
	match def.metric:
		"wins":
			p += 1 if win else 0
		"games":
			p += 1
		"captures":
			p += int(s.captures)
		"wins_category":
			p += 1 if win and r.category == arg else 0
		"quick_mate_20":
			p += 1 if win and r.reason == "checkmate" and int(r.moves) < 20 else 0
		"win_keep_queen":
			p += 1 if win and not s.lost_queen else 0
		"games_mode":
			p += 1 if r.mode == arg else 0
		"cards_played":
			p += int(s.cards_played)
		"wins_mode":
			p += 1 if win and r.mode == arg else 0
		"promotions":
			p += int(s.promotions)
		"captures_in_game_3":
			p += 1 if int(s.captures) >= 3 else 0
		"castle_streak":
			p = p + 1 if s.castled else 0
		"modes_won":
			var won: Array = q.get("modes", [])
			if win and not r.mode in won:
				won.append(r.mode)
			q["modes"] = won
			p = won.size()
		"win_streak_pairs":
			var streak: int = int(q.get("streak", 0))
			streak = streak + 1 if win else 0
			if streak >= 3:
				p += 1
				streak = 0
			q["streak"] = streak
		"capture_types_all":
			var types: Array = q.get("types", [])
			for k in s.captured_types:
				if not str(k) in types and int(k) != Piece.KING:
					types.append(str(k))
			q["types"] = types
			p = types.size()
		"pawn_captures":
			p += int(s.pawn_captures)
		"pawn_rank4":
			p += 1 if r.pawn_rank4_alive else 0
		"queen_sac_win":
			p += 1 if win and s.lost_queen else 0
		"promote_queen_win":
			p += 1 if win and int(s.promoted_queen) > 0 else 0
		"blitz_win_streak":
			if r.category == "blitz":
				p = p + 1 if win else 0
		"rapid_win_under_8min":
			p += 1 if win and r.category == "rapid" and int(r.duration_ms) < 480000 else 0
		"card_types_all":
			var cards: Array = q.get("cards", [])
			for k in s.card_types:
				if not str(k) in cards:
					cards.append(str(k))
			q["cards"] = cards
			p = cards.size()
		"fog_final_win":
			p += 1 if win and int(r.final_card) == Cards.FOG else 0
		"uno_win_streak":
			if r.mode == "uno":
				p = p + 1 if win else 0
		"dice_king_rolls_win":
			p += 1 if win and r.mode == "dice" and int(s.dice_king_rolls) > 3 else 0
		"triple_turn":
			p += int(s.triple_turns)
		"all_multi_win":
			p += 1 if win and r.mode == "dice" and s.all_multi and int(s.dice_turns) > 0 else 0
	q["progress"] = mini(p, int(def.target))
