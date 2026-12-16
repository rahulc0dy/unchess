class_name Backend
extends RefCounted
## The one gateway to the player's account data (profile, wallet, quests,
## achievements, Elo, shop). Callers always `await` these methods: the local
## implementation answers at once, an online one will make HTTP calls.
## Swap LocalBackend for e.g. HttpBackend in Services to go online.

signal profile_changed


func load() -> Dictionary:
	return _todo("load")


func profile() -> Dictionary:
	return _todo("profile")


## {claimed: bool, coins: int, streak: int, achievements: Array}
func claim_daily_login() -> Dictionary:
	return _todo("claim_daily_login")


## {daily: Array, weekly: Array, chains: Array, rerolls_left: int, reroll_cost: int}
func quests() -> Dictionary:
	return _todo("quests")


## {ok, error}
func reroll_quest(_slot: int) -> Dictionary:
	return _todo("reroll_quest")


## result: GameResult.from_match(). Returns what changed:
## {coins, xp, level_ups, unlocks, elo_before, elo_after, quests_completed, achievements}
func report_game_result(_result: Dictionary) -> Dictionary:
	return _todo("report_game_result")


func achievements() -> Array:
	_todo("achievements")
	return []


func shop() -> Array:
	_todo("shop")
	return []


func buy(_item_id: String) -> Dictionary:
	return _todo("buy")


func equip(_item_id: String) -> Dictionary:
	return _todo("equip")


func set_username(_name: String) -> void:
	_todo("set_username")


func set_title(_title: String) -> void:
	_todo("set_title")


func set_dev_unlock_all(_on: bool) -> void:
	_todo("set_dev_unlock_all")


func is_mode_unlocked(_mode: String) -> bool:
	_todo("is_mode_unlocked")
	return false


func reset_progress() -> void:
	_todo("reset_progress")


func _todo(name: String) -> Dictionary:
	push_error("Backend.%s not implemented" % name)
	return {}
