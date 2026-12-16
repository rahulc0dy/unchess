extends Node
## Autoload "Services": the backend instance, sounds, scene hand-off state and
## the Android back button. Going online = construct a different Backend here.

const SCENES := {
	"menu": "res://scenes/main_menu.tscn",
	"setup": "res://scenes/play_setup.tscn",
	"game": "res://scenes/game/game_screen.tscn",
	"quests": "res://scenes/quests.tscn",
	"achievements": "res://scenes/achievements.tscn",
	"profile": "res://scenes/profile.tscn",
	"shop": "res://scenes/shop.tscn",
	"online": "res://scenes/online_lobby.tscn",
}

var backend: Backend
var sfx: Sfx
var pending_config: MatchConfig
var last_config: MatchConfig      # the most recent game, for "Play again" on Home
var setup_mode := ""              # mode to preselect when opening New game
var setup_online := false         # open New game with "Friend online" picked
var play_online := false          # the game screen shows Online.game instead of pending_config


func _enter_tree() -> void:
	if Protocol.running_as_server():
		return    # no player save or sounds on the game server
	var save_path := "user://save.json"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--save="):
			save_path = a.trim_prefix("--save=")
	backend = LocalBackend.new(save_path)
	backend.load()
	sfx = Sfx.new()
	add_child(sfx)


func goto(scene: String) -> void:
	get_tree().change_scene_to_file(SCENES.get(scene, scene))


## A sensible default match (used when the game scene is opened directly).
func default_config() -> MatchConfig:
	var c := MatchConfig.new()
	c.seed = randi()
	return c


## Android back: close a sheet first, then let the screen decide, else go Home.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		go_back()


func go_back() -> void:
	if UiKit.close_top_sheet():
		return
	var s := get_tree().current_scene
	if s and s.has_method("on_back"):
		s.on_back()
	elif s and s.scene_file_path != SCENES.menu:
		goto("menu")
	else:
		get_tree().quit()
