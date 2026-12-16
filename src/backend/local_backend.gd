class_name LocalBackend
extends Backend
## Offline backend: keeps the account in a JSON file under user://.
## The save layout mirrors the planned PostgreSQL tables so a migration is a
## straight copy: user, games, user_achievements, user_quests, user_cosmetics,
## transactions.

const VERSION := 1
const MAX_GAMES := 50
const MAX_TRANSACTIONS := 500
const DAILY_COUNT := 3
const WEEKLY_COUNT := 2

var path: String
var now_fn: Callable
var tz_offset: int
var data: Dictionary = {}
## Signed in: the name belongs to the account and can't be edited here.
var username_locked := false


func _init(p_path := "user://save.json", p_now: Callable = Callable()) -> void:
	path = p_path
	now_fn = p_now
	tz_offset = int(Time.get_time_zone_from_system().get("bias", 0)) * 60


# ---------------------------------------------------------------- time

func _now() -> int:
	return int(now_fn.call()) if now_fn.is_valid() else int(Time.get_unix_time_from_system())


func _day() -> int:
	return floori((_now() + tz_offset) / 86400.0)


## Monday-based week index (1970-01-01 was a Thursday).
func _week() -> int:
	return floori((_day() + 3) / 7.0)


# ---------------------------------------------------------------- persistence

static func _defaults() -> Dictionary:
	return {
		"version": VERSION,
		"user": {
			"id": "local-%d" % (Time.get_ticks_usec() ^ int(Time.get_unix_time_from_system())),
			"username": "Player", "level": 1, "xp": 0, "coins": 0, "gems": 0,
			"elo": {"standard": Elo.START, "uno": Elo.START, "dice": Elo.START},
			"title": "", "titles": [], "badges": [],
		},
		"games": [],
		"user_achievements": {},
		"user_quests": {
			"daily": [], "weekly": [], "daily_day": -1, "week": -1, "rerolls_used": 0,
			"chains": {},
		},
		"user_cosmetics": {
			"owned": ["board_classic", "pieces_classic", "frame_none"],
			"equipped": Cosmetics.DEFAULTS.duplicate(),
		},
		"transactions": [],
		"lifetime": AchievementDefs.blank_lifetime(),
		"login": {"last_day": -100000, "streak": 0},
		"settings": {"dev_unlock_all": false},
		"seen_day": -100000,
	}


func load() -> Dictionary:
	data = _defaults()
	if FileAccess.file_exists(path):
		var text := FileAccess.get_file_as_string(path)
		var json := JSON.new()
		var parsed = json.data if json.parse(text) == OK else null
		if parsed is Dictionary and parsed.has("user") and _same_shape(parsed, data):
			_merge_defaults(parsed, data)
			data = _normalize(parsed)
		else:
			var bad := path.get_basename() + ".bad.json"
			DirAccess.copy_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(bad))
			push_warning("Save file was unreadable; kept a copy at %s and started fresh." % bad)
	_refresh_periods()
	save()
	return data


## A save is usable only if every section it has matches the default's type
## (numbers are interchangeable: JSON turns ints into floats).
static func _same_shape(got: Dictionary, want: Dictionary, depth := 0) -> bool:
	for k in want:
		if not got.has(k) or want[k] == null:
			continue
		var a = got[k]
		var b = want[k]
		var num := [TYPE_INT, TYPE_FLOAT]
		if typeof(a) != typeof(b) and not (typeof(a) in num and typeof(b) in num):
			return false
		if b is Dictionary and depth < 2 and not _same_shape(a, b, depth + 1):
			return false
	return true


func profile() -> Dictionary:
	return data


## quiet: write without telling listeners (used when adopting the account's copy,
## which must not be sent straight back to the server).
func save(quiet := false) -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write save file %s" % tmp)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if not quiet:
		profile_changed.emit()


## Takes a progress document from the account. Refuses anything that isn't
## shaped like a save; keeps this device's settings. True if taken.
func adopt(doc) -> bool:
	if not (doc is Dictionary) or not (doc.get("user") is Dictionary):
		return false
	var fresh := _defaults()
	var d: Dictionary = (doc as Dictionary).duplicate(true)
	if not _same_shape(d, fresh):
		return false
	_merge_defaults(d, fresh)
	d = _normalize(d)
	d.settings = (data.get("settings", fresh.settings) as Dictionary).duplicate(true)
	if username_locked:
		d.user.username = data.user.username
	data = d
	_refresh_periods()
	save(true)          # quiet: Account tells the screens (progress_changed)
	return true


## Nothing played or earned yet: a fresh install.
func is_untouched() -> bool:
	var owned: Array = data.user_cosmetics.owned
	return int(data.user.level) == 1 and int(data.user.xp) == 0 and data.games.is_empty() \
		and owned.size() == _defaults().user_cosmetics.owned.size()


func lock_username(name: String) -> void:
	username_locked = true
	if data.user.username != name:
		data.user.username = name
		save()


## Missing keys (older saves) get their default value.
static func _merge_defaults(target: Dictionary, defaults: Dictionary) -> void:
	for k in defaults:
		if not target.has(k):
			target[k] = defaults[k]
		elif target[k] is Dictionary and defaults[k] is Dictionary and k != "chains" and k != "user_achievements":
			_merge_defaults(target[k], defaults[k])


## JSON turns every number into a float; make whole numbers ints again.
static func _normalize(v):
	if v is Dictionary:
		for k in v:
			v[k] = _normalize(v[k])
		return v
	if v is Array:
		for i in v.size():
			v[i] = _normalize(v[i])
		return v
	if v is float and v == floorf(v) and absf(v) < 9.0e15:
		return int(v)
	return v


# ---------------------------------------------------------------- wallet

func _add_coins(amount: int, source: String) -> void:
	if amount == 0:
		return
	data.user.coins += amount
	data.transactions.append({
		"type": "earn" if amount > 0 else "spend", "amount": amount, "currency": "coins",
		"source": source, "created_at": _now(),
	})
	if data.transactions.size() > MAX_TRANSACTIONS:
		data.transactions = data.transactions.slice(-MAX_TRANSACTIONS)


func _grant(id: String, unlocks: Array) -> void:
	if id.begins_with("title_"):
		var title := id.trim_prefix("title_").capitalize()
		if id == "title_queens_pawn":
			title = "Queen's Pawn"
		if not title in data.user.titles:
			data.user.titles.append(title)
			unlocks.append("Title: " + title)
	elif id.begins_with("badge_"):
		if not id in data.user.badges:
			data.user.badges.append(id)
			unlocks.append("Badge: " + id.trim_prefix("badge_").capitalize())
	elif id.begins_with("mode_"):
		unlocks.append("Mode: " + ("Uno Chess" if id == "mode_uno" else "Dice Chess"))
	else:
		var item := Cosmetics.find(id)
		if not item.is_empty() and not id in data.user_cosmetics.owned:
			data.user_cosmetics.owned.append(id)
			unlocks.append("%s: %s" % [item.type.capitalize(), item.name])


# ---------------------------------------------------------------- daily login

func claim_daily_login() -> Dictionary:
	var day := _day()
	var login: Dictionary = data.login
	if day <= int(login.last_day):
		return {"claimed": false, "coins": 0, "streak": int(login.streak), "achievements": []}
	login.streak = int(login.streak) + 1 if day == int(login.last_day) + 1 else 1
	login.last_day = day
	data.lifetime.login_streak = login.streak
	_add_coins(Economy.DAILY_LOGIN, "daily_login")
	var summary := _new_summary()
	_check_achievements({}, summary)
	_apply_xp(summary)
	save()
	return {"claimed": true, "coins": Economy.DAILY_LOGIN, "streak": login.streak, "achievements": summary.achievements}


# ---------------------------------------------------------------- quests

func _refresh_periods() -> void:
	var uq: Dictionary = data.user_quests
	var day := _day()
	if day > int(uq.daily_day):
		uq.daily_day = day
		uq.rerolls_used = 0
		uq.daily = _pick(_playable(QuestDefs.DAILY), DAILY_COUNT, day * 7919 + 1)
	var week := _week()
	if week > int(uq.week):
		uq.week = week
		uq.weekly = _pick(_playable(QuestDefs.WEEKLY), WEEKLY_COUNT, week * 104729 + 2)
	for c in QuestDefs.CHAINS:
		if not uq.chains.has(c.id):
			uq.chains[c.id] = {"step": 0, "q": {"progress": 0}, "done": false}


## Quests the player can complete with the modes they have unlocked.
func _playable(pool: Array) -> Array:
	return pool.filter(func(q):
		return QuestDefs.modes_needed(q).all(func(m): return is_mode_unlocked(m)))


func _pick(pool: Array, n: int, seed: int) -> Array:
	var ids: Array = pool.map(func(q): return q.id)
	SeededRng.new(seed).shuffle(ids)
	return ids.slice(0, n).map(func(id): return {"id": id, "progress": 0, "done": false})


func quests() -> Dictionary:
	_refresh_periods()
	var uq: Dictionary = data.user_quests
	var chains: Array = []
	for c in QuestDefs.CHAINS:
		var st: Dictionary = uq.chains[c.id]
		var step: int = int(st.step)
		chains.append({
			"id": c.id, "name": c.name, "blurb": c.blurb, "unlock_level": c.unlock_level,
			"unlocked": int(data.user.level) >= int(c.unlock_level), "step": step, "done": st.done,
			"steps": c.steps, "progress": int(st.q.progress),
		})
	return {
		"daily": uq.daily.map(_view), "weekly": uq.weekly.map(_view), "chains": chains,
		"rerolls_left": maxi(0, Economy.FREE_REROLLS - int(uq.rerolls_used)),
		"reroll_cost": 0 if int(uq.rerolls_used) < Economy.FREE_REROLLS else Economy.REROLL_COST,
	}


func _view(q: Dictionary) -> Dictionary:
	var def := QuestDefs.find(q.id)
	return {"id": q.id, "text": def.text, "coins": def.coins, "target": def.target, "progress": int(q.progress), "done": q.done}


func reroll_quest(slot: int) -> Dictionary:
	_refresh_periods()
	var uq: Dictionary = data.user_quests
	if slot < 0 or slot >= uq.daily.size():
		return {"ok": false, "error": "bad_slot"}
	if uq.daily[slot].done:
		return {"ok": false, "error": "already_done"}
	var cost := 0 if int(uq.rerolls_used) < Economy.FREE_REROLLS else Economy.REROLL_COST
	if int(data.user.coins) < cost:
		return {"ok": false, "error": "insufficient_coins"}
	var current: Array = uq.daily.map(func(q): return q.id)
	var options: Array = _playable(QuestDefs.DAILY).filter(func(q): return not q.id in current)
	if options.is_empty():
		return {"ok": false, "error": "no_options"}
	var rng := SeededRng.new(_now() + int(uq.rerolls_used) * 31 + slot)
	uq.daily[slot] = {"id": options[rng.range_int(0, options.size() - 1)].id, "progress": 0, "done": false}
	uq.rerolls_used = int(uq.rerolls_used) + 1
	_add_coins(-cost, "quest_reroll")
	save()
	return {"ok": true, "error": "", "quests": quests()}


# ---------------------------------------------------------------- game results

func _new_summary() -> Dictionary:
	return {"coins": 0, "xp": 0, "level_ups": [], "unlocks": [], "elo_before": 0, "elo_after": 0,
		"quests_completed": [], "achievements": [], "pending_xp": 0, "outcome": ""}


func report_game_result(r: Dictionary) -> Dictionary:
	var summary := _new_summary()
	if not r.get("rated", true):
		summary.erase("pending_xp")
		return summary
	_refresh_periods()
	var coins_before := int(data.user.coins)
	var outcome: String = r.outcome
	summary.outcome = outcome
	# rewards
	var reward := Economy.game_reward(r.category, outcome, r.quick_mate)
	_add_coins(reward.coins, "game_" + outcome)
	summary.pending_xp += reward.xp
	# elo (separate per mode)
	var mode: String = r.mode
	var before := int(data.user.elo.get(mode, Elo.START))
	var score := 1.0 if outcome == "win" else (0.0 if outcome == "loss" else 0.5)
	var after := Elo.update(before, int(r.opponent_rating), score)
	data.user.elo[mode] = after
	summary.elo_before = before
	summary.elo_after = after
	# lifetime counters
	var life: Dictionary = data.lifetime
	var s: Dictionary = r.stats
	life.games += 1
	life.games_by_mode[mode] = int(life.games_by_mode.get(mode, 0)) + 1
	life.captures += int(s.captures)
	life.promotions += int(s.promotions)
	life.cards_played += int(s.cards_played)
	match outcome:
		"win":
			life.wins += 1
			life.win_streak += 1
			life.best_streak = maxi(int(life.best_streak), int(life.win_streak))
			life.wins_by_mode[mode] = int(life.wins_by_mode.get(mode, 0)) + 1
			if r.endgame:
				life.endgame_wins += 1
			if int(r.mate_piece) > 0 and not int(r.mate_piece) in life.mate_pieces:
				life.mate_pieces.append(int(r.mate_piece))
		"loss":
			life.losses += 1
			life.win_streak = 0
		_:
			life.draws += 1
			life.win_streak = 0
	data.games.append({
		"mode": mode, "time_control": r.time_control, "outcome": outcome, "reason": r.reason,
		"opponent_rating": r.opponent_rating, "moves": r.moves, "duration_ms": r.duration_ms,
		"elo_after": after, "created_at": _now(), "pgn": " ".join(r.get("san", [])),
	})
	if data.games.size() > MAX_GAMES:
		data.games = data.games.slice(-MAX_GAMES)
	_advance_quests(r, summary)
	_check_achievements(r, summary)
	_apply_xp(summary)
	summary.coins = int(data.user.coins) - coins_before
	save()
	return summary


func _advance_quests(r: Dictionary, summary: Dictionary) -> void:
	var uq: Dictionary = data.user_quests
	for kind in ["daily", "weekly"]:
		for q in uq[kind]:
			if q.done:
				continue
			var def := QuestDefs.find(q.id)
			QuestDefs.advance(def, r, q)
			if int(q.progress) >= int(def.target):
				q.done = true
				_add_coins(int(def.coins), "quest:" + q.id)
				summary.pending_xp += Economy.DAILY_QUEST_XP if kind == "daily" else Economy.WEEKLY_QUEST_XP
				summary.quests_completed.append(def.text)
				data.lifetime.quests_completed += 1
	for c in QuestDefs.CHAINS:
		var st: Dictionary = uq.chains[c.id]
		if st.done or int(data.user.level) < int(c.unlock_level):
			continue
		var step: Dictionary = c.steps[int(st.step)]
		QuestDefs.advance(step, r, st.q)
		if int(st.q.progress) >= int(step.target):
			_add_coins(int(step.coins), "chain:%s:%d" % [c.id, int(st.step) + 1])
			summary.pending_xp += Economy.SIDE_QUEST_XP
			summary.quests_completed.append("%s — %s" % [c.name, step.text])
			data.lifetime.quests_completed += 1
			if step.has("reward_extra"):
				_grant(step.reward_extra, summary.unlocks)
			st.step = int(st.step) + 1
			st.q = {"progress": 0}
			if int(st.step) >= c.steps.size():
				st.done = true


func _check_achievements(r: Dictionary, summary: Dictionary) -> void:
	data.lifetime.level = int(data.user.level)
	for a in AchievementDefs.ALL:
		if data.user_achievements.has(a.id):
			continue
		if AchievementDefs.check(a, data.lifetime, r):
			data.user_achievements[a.id] = _now()
			_add_coins(int(a.coins), "achievement:" + a.id)
			summary.pending_xp += AchievementDefs.xp_for(a)
			summary.achievements.append(a.name)
			if a.has("title"):
				_grant("title_" + str(a.title).to_lower(), summary.unlocks)


## Apply pending XP; level-ups pay coins, grant unlocks and may unlock achievements.
func _apply_xp(summary: Dictionary) -> void:
	var guard := 0
	while int(summary.pending_xp) > 0 and guard < 10:
		guard += 1
		var gained := int(summary.pending_xp)
		summary.pending_xp = 0
		summary.xp += gained
		var res := Economy.apply_xp(int(data.user.level), int(data.user.xp), gained)
		data.user.level = res.level
		data.user.xp = res.xp
		for lv in res.level_ups:
			summary.level_ups.append(lv)
			_add_coins(Economy.levelup_coins(lv), "level_up_%d" % lv)
			for id in Economy.unlocks_for(lv):
				_grant(id, summary.unlocks)
		if not res.level_ups.is_empty():
			_check_achievements({}, summary)
	summary.erase("pending_xp")


func achievements() -> Array:
	var out: Array = []
	for a in AchievementDefs.ALL:
		var d: Dictionary = a.duplicate()
		d["unlocked_at"] = int(data.user_achievements.get(a.id, 0))
		d["xp"] = AchievementDefs.xp_for(a)
		out.append(d)
	return out


# ---------------------------------------------------------------- shop

func shop() -> Array:
	var out: Array = []
	for it in Cosmetics.ITEMS:
		var d: Dictionary = it.duplicate(true)
		d["owned"] = it.id in data.user_cosmetics.owned
		d["equipped"] = data.user_cosmetics.equipped.get(it.type, "") == it.id
		out.append(d)
	return out


func buy(item_id: String) -> Dictionary:
	var it := Cosmetics.find(item_id)
	if it.is_empty():
		return {"ok": false, "error": "unknown_item"}
	if it.get("coming_soon", false) or int(it.cost_coins) < 0:
		return {"ok": false, "error": "not_for_sale"}
	if item_id in data.user_cosmetics.owned:
		return {"ok": false, "error": "owned"}
	if int(data.user.coins) < int(it.cost_coins):
		return {"ok": false, "error": "insufficient_coins"}
	_add_coins(-int(it.cost_coins), "shop:" + item_id)
	data.user_cosmetics.owned.append(item_id)
	save()
	return {"ok": true, "error": ""}


func equip(item_id: String) -> Dictionary:
	var it := Cosmetics.find(item_id)
	if it.is_empty() or not item_id in data.user_cosmetics.owned:
		return {"ok": false, "error": "not_owned"}
	data.user_cosmetics.equipped[it.type] = item_id
	save()
	return {"ok": true, "error": ""}


func set_username(name: String) -> void:
	if username_locked:
		return
	name = name.strip_edges().substr(0, 20)
	if name != "" and name != data.user.username:
		data.user.username = name
		save()


func set_title(title: String) -> void:
	if title == "" or title in data.user.titles:
		data.user.title = title
		save()


# ---------------------------------------------------------------- settings

func set_dev_unlock_all(on: bool) -> void:
	data.settings.dev_unlock_all = on
	save()


func is_mode_unlocked(mode: String) -> bool:
	return data.settings.dev_unlock_all or int(data.user.level) >= Economy.mode_unlock_level(mode)


func reset_progress() -> void:
	var dev: bool = data.settings.dev_unlock_all
	data = _defaults()
	data.settings.dev_unlock_all = dev
	_refresh_periods()
	save()
