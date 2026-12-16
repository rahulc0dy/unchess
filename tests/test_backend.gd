extends RefCounted

const TMeta := preload("res://tests/test_meta.gd")
const T0 := 1800000000   # a fixed instant; days are computed with tz_offset 0
const DAY := 86400

var clock := {"t": T0}
var paths: Array[String] = []


func _backend(name: String, fresh := true) -> LocalBackend:
	var path := "user://test_%s.json" % name
	if fresh:
		for p in [path, path.get_basename() + ".bad.json"]:
			if FileAccess.file_exists(p):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	paths.append(path)
	var b := LocalBackend.new(path, func(): return clock.t)
	b.tz_offset = 0
	return b


func _sources(b: LocalBackend) -> Array:
	return b.data.transactions.map(func(tx): return tx.source)


func test_new_profile_defaults(t) -> void:
	clock.t = T0
	var b := _backend("defaults")
	var p: Dictionary = await b.load()
	t.eq(p.user.level, 1)
	t.eq(p.user.coins, 0)
	t.eq(p.user.elo, {"standard": 1000, "uno": 1000, "dice": 1000})
	t.ok("board_classic" in p.user_cosmetics.owned)
	t.eq(p.user_cosmetics.equipped.pieces, "pieces_classic")


func test_save_load_roundtrip(t) -> void:
	clock.t = T0
	var b := _backend("roundtrip")
	await b.load()
	b.data.user.coins = 123
	b.save()
	var b2 := _backend("roundtrip", false)
	var p: Dictionary = await b2.load()
	t.eq(p.user.coins, 123)
	t.eq(typeof(p.user.coins), TYPE_INT, "ints survive JSON")


func test_corrupt_save_recovers(t) -> void:
	clock.t = T0
	var b := _backend("corrupt")
	var f := FileAccess.open("user://test_corrupt.json", FileAccess.WRITE)
	f.store_string("{not json at all")
	f.close()
	var p: Dictionary = await b.load()
	t.eq(p.user.level, 1)
	t.ok(FileAccess.file_exists("user://test_corrupt.bad.json"), "bad copy kept")


func test_daily_login(t) -> void:
	clock.t = T0
	var b := _backend("login")
	await b.load()
	var r: Dictionary = await b.claim_daily_login()
	t.ok(r.claimed)
	t.eq(r.coins, 15)
	t.eq(b.data.user.coins, 15)
	t.ok(not (await b.claim_daily_login()).claimed, "same day")
	clock.t = T0 + DAY
	r = await b.claim_daily_login()
	t.eq(r.streak, 2)


func test_streak_breaks(t) -> void:
	clock.t = T0
	var b := _backend("streak")
	await b.load()
	await b.claim_daily_login()
	clock.t = T0 + 2 * DAY
	var r: Dictionary = await b.claim_daily_login()
	t.eq(r.streak, 1)


func test_clock_backwards(t) -> void:
	clock.t = T0
	var b := _backend("backwards")
	await b.load()
	await b.claim_daily_login()
	var before: Array = (await b.quests()).daily.map(func(q): return q.id)
	clock.t = T0 - 3 * DAY
	t.ok(not (await b.claim_daily_login()).claimed)
	var after: Array = (await b.quests()).daily.map(func(q): return q.id)
	t.eq(after, before, "no reset")
	t.eq(b.data.user.coins, 15)


func test_daily_reset_across_midnight(t) -> void:
	clock.t = T0
	var b := _backend("midnight")
	await b.load()
	var q1: Dictionary = await b.quests()
	t.eq(q1.daily.size(), 3)
	t.eq(q1.weekly.size(), 2)
	await b.reroll_quest(0)
	t.eq((await b.quests()).rerolls_left, 0)
	var day1: Array = (await b.quests()).daily.map(func(q): return q.id)
	var changed := false
	for i in range(1, 8):
		clock.t = T0 + i * DAY
		var ids: Array = (await b.quests()).daily.map(func(q): return q.id)
		if ids != day1:
			changed = true
	t.ok(changed, "daily quests change on later days")
	t.eq((await b.quests()).rerolls_left, 1, "free reroll restored")


func test_reroll_costs(t) -> void:
	clock.t = T0
	var b := _backend("reroll")
	await b.load()
	var r: Dictionary = await b.reroll_quest(1)
	t.ok(r.ok, "free reroll")
	t.eq(b.data.user.coins, 0)
	r = await b.reroll_quest(1)
	t.eq(r.error, "insufficient_coins")
	b.data.user.coins = 60
	r = await b.reroll_quest(1)
	t.ok(r.ok)
	t.eq(b.data.user.coins, 10)
	t.ok("quest_reroll" in _sources(b))


func test_report_win(t) -> void:
	clock.t = T0
	var b := _backend("win")
	await b.load()
	var r: Dictionary = await b.report_game_result(TMeta.fake_result())
	t.eq(r.elo_before, 1000)
	t.eq(r.elo_after, 1024)
	t.eq(b.data.user.elo.standard, 1024)
	t.ok("First Blood" in r.achievements)
	t.ok("game_win" in _sources(b))
	t.ok(r.coins >= 70, "game + first blood")
	t.eq(b.data.games.size(), 1)
	t.eq(b.data.lifetime.wins, 1)


func test_unrated_ignored(t) -> void:
	clock.t = T0
	var b := _backend("unrated")
	await b.load()
	var r: Dictionary = await b.report_game_result(TMeta.fake_result({"rated": false}))
	t.eq(r.coins, 0)
	t.eq(b.data.lifetime.games, 0)


func test_level_up_rewards(t) -> void:
	clock.t = T0
	var b := _backend("levelup")
	await b.load()
	b.data.user.xp = 90
	var r: Dictionary = await b.report_game_result(TMeta.fake_result())
	t.ok(2 in r.level_ups)
	t.ok("level_up_2" in _sources(b))
	var tx: Array = b.data.transactions.filter(func(x): return x.source == "level_up_2")
	t.eq(tx[0].amount, 100)


func test_mode_locks(t) -> void:
	clock.t = T0
	var b := _backend("locks")
	await b.load()
	t.ok(not b.is_mode_unlocked("uno"))
	t.ok(b.is_mode_unlocked("standard"))
	b.data.user.level = 10
	t.ok(b.is_mode_unlocked("uno"))
	t.ok(not b.is_mode_unlocked("dice"))
	b.set_dev_unlock_all(true)
	t.ok(b.is_mode_unlocked("dice"))


func test_buy_and_equip(t) -> void:
	clock.t = T0
	var b := _backend("shop")
	await b.load()
	t.eq((await b.buy("board_walnut")).error, "insufficient_coins")
	t.eq((await b.buy("season_pass")).error, "not_for_sale")
	b.data.user.coins = 600
	t.ok((await b.buy("board_walnut")).ok)
	t.eq(b.data.user.coins, 100)
	t.ok("board_walnut" in b.data.user_cosmetics.owned)
	t.ok((await b.equip("board_walnut")).ok)
	t.eq(b.data.user_cosmetics.equipped.board, "board_walnut")
	t.eq((await b.equip("board_ocean")).error, "not_owned")
	var spend: Array = b.data.transactions.filter(func(x): return x.source == "shop:board_walnut")
	t.eq(spend[0].amount, -500)
	t.eq(spend[0].currency, "coins")


func test_wrong_shape_save_recovers(t) -> void:
	clock.t = T0
	var b := _backend("shape")
	var f := FileAccess.open("user://test_shape.json", FileAccess.WRITE)
	f.store_string('{"user": "x", "user_quests": null}')
	f.close()
	var p: Dictionary = await b.load()
	t.eq(p.user.level, 1)
	t.ok(FileAccess.file_exists("user://test_shape.bad.json"), "bad copy kept")
	t.eq((await b.quests()).daily.size(), 3)


func test_no_quests_for_locked_modes(t) -> void:
	clock.t = T0
	var b := _backend("locked_q")
	await b.load()
	var locked := ["d_play_uno", "d_cards5", "d_win_dice", "w_cards", "w_dice", "w_explorer"]
	for i in 40:
		clock.t = T0 + i * 86400
		var q: Dictionary = await b.quests()
		for item in q.daily + q.weekly:
			t.ok(not item.id in locked, "day %d offered %s at level 1" % [i, item.id])
		var r: Dictionary = await b.reroll_quest(0)
		if r.ok:
			t.ok(not r.quests.daily[0].id in locked, "reroll offered %s" % r.quests.daily[0].id)
