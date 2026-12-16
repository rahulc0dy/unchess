extends RefCounted

const TM := preload("res://tests/test_match.gd")


static func fake_result(over := {}) -> Dictionary:
	var r := {
		"mode": "standard", "time_control": "blitz_5_0", "category": "blitz", "outcome": "win",
		"reason": "checkmate", "rated": true, "opponent_rating": 1200, "difficulty": 2, "moves": 30,
		"duration_ms": 200000, "time_used_ms": 100000, "quick_mate": false,
		"stats": MatchStats._blank(), "opp_stats": MatchStats._blank(), "mate_piece": Piece.QUEEN,
		"endgame": false, "comeback": false, "pawn_rank4_alive": false, "final_card": -1,
	}
	r.merge(over, true)
	return r


func test_rewards(t) -> void:
	t.eq(Economy.game_reward("blitz", "win", false), {"coins": 20, "xp": 35})
	t.eq(Economy.game_reward("blitz", "loss", false), {"coins": 6, "xp": 11})
	t.eq(Economy.game_reward("classical", "draw", false), {"coins": 30, "xp": 50})
	t.eq(Economy.game_reward("bullet", "win", true), {"coins": 10, "xp": 40})


func test_level_curve(t) -> void:
	t.eq(Economy.xp_to_next(1), 100)
	t.eq(Economy.xp_to_next(5), 952)
	t.eq(Economy.xp_to_next(10), 2512)
	t.eq(Economy.apply_xp(1, 90, 30), {"level": 2, "xp": 20, "level_ups": [2]})
	t.eq(Economy.apply_xp(1, 0, 100 + 264 + 5).level, 3)
	t.eq(Economy.levelup_coins(7), 350)
	t.ok("mode_uno" in Economy.unlocks_for(10))
	t.ok("mode_dice" in Economy.unlocks_for(15))
	t.eq(Economy.unlocks_for(5).size(), 1, "cosmetic every 5 levels")


func test_elo(t) -> void:
	t.eq(Elo.update(1000, 1000, 1.0), 1016)
	t.eq(Elo.update(1000, 1200, 1.0), 1024)
	t.eq(Elo.update(1000, 800, 0.0), 976)
	t.eq(Elo.tier(500), "Wooden")
	t.eq(Elo.tier(1550), "Gold")
	t.eq(Elo.tier(2400), "Grandmaster")
	t.eq(Elo.AI_RATING[3], 1600)


func test_quest_progress(t) -> void:
	var r := fake_result()
	var wins := {"progress": 0}
	QuestDefs.advance(QuestDefs.find("d_win1"), r, wins)
	t.eq(wins.progress, 1)
	var blitz := {"progress": 0}
	QuestDefs.advance(QuestDefs.find("d_win_blitz"), r, blitz)
	t.eq(blitz.progress, 1)
	var dice := {"progress": 0}
	QuestDefs.advance(QuestDefs.find("d_win_dice"), r, dice)
	t.eq(dice.progress, 0, "standard win is not a dice win")
	var castle := {"progress": 2}
	QuestDefs.advance(QuestDefs.find("d_castle3"), r, castle)
	t.eq(castle.progress, 0, "streak broken")
	var hunter := {"progress": 0}
	var s := MatchStats._blank()
	s.captured_types = {"1": 2, "2": 1}
	QuestDefs.advance(QuestDefs.find("w_hunter"), fake_result({"stats": s}), hunter)
	t.eq(hunter.progress, 2)
	var streak := {"progress": 0}
	for i in 3:
		QuestDefs.advance(QuestDefs.find("w_streak"), r, streak)
	t.eq(streak.progress, 1, "one triple streak")


func test_achievement_checks(t) -> void:
	var life := AchievementDefs.blank_lifetime()
	life.wins = 1
	t.ok(AchievementDefs.check(AchievementDefs.find("first_blood"), life, fake_result()))
	var s := MatchStats._blank()
	t.ok(AchievementDefs.check(AchievementDefs.find("immortal"), life, fake_result({"stats": s})), "no pieces lost")
	s.pieces_lost = 1
	t.ok(not AchievementDefs.check(AchievementDefs.find("immortal"), life, fake_result({"stats": s})))
	t.ok(AchievementDefs.check(AchievementDefs.find("wild_thing"), life, fake_result({"mode": "uno", "final_card": Cards.WILD_PROMOTE})))


func test_game_result_from_match(t) -> void:
	var gm := TM.make_match()
	gm.config.players[1] = {"kind": "ai", "name": "CPU", "difficulty": 3}
	gm.start()
	TM.play(gm, ["f2f3", "e7e5", "g2g4", "d8h4"])
	var r := GameResult.from_match(gm, 1)
	t.eq(r.outcome, "win")
	t.eq(r.reason, "checkmate")
	t.ok(r.quick_mate, "mate in 2 moves")
	t.eq(r.mate_piece, Piece.QUEEN)
	t.eq(GameResult.from_match(gm, 0).outcome, "loss")
	t.eq(GameResult.from_match(gm, 0).opponent_rating, 1600)
	var back = JSON.parse_string(JSON.stringify(r))
	t.ok(back is Dictionary, "plain data")


func test_counts(t) -> void:
	t.eq(QuestDefs.DAILY.size(), 12)
	t.eq(QuestDefs.WEEKLY.size(), 8)
	t.eq(QuestDefs.CHAINS.size(), 4)
	for c in QuestDefs.CHAINS:
		t.eq(c.steps.size(), 5, c.id)
	t.eq(AchievementDefs.ALL.size(), 24)
	var ids := {}
	for a in AchievementDefs.ALL:
		ids[a.id] = true
	t.eq(ids.size(), 24, "unique ids")
	t.ok(Cosmetics.find("board_classic").size() > 0)
	for id in Cosmetics.LEVEL_TRACK.values():
		t.ok(Cosmetics.find(id).size() > 0, "track item " + id)


func test_mate_collection_needs_five_types(t) -> void:
	var life := AchievementDefs.blank_lifetime()
	life.mate_pieces = [1, 2, 3, 4, 5]
	t.ok(AchievementDefs.check(AchievementDefs.find("mate_collection"), life, {}))
