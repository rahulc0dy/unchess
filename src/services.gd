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

signal backend_changed     # the save file in use changed (signed in or out)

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
	if not _under_test():
		var here := OS.get_user_data_dir()
		FormerName.carry_over(FormerName.old_dir(here), here)
	backend = LocalBackend.new(startup_save_path())
	backend.load()
	sfx = Sfx.new()
	add_child(sfx)
	get_tree().root.size_changed.connect(fit_width)
	fit_width.call_deferred()


## The save the app opens at launch: the player's, a --save= one for tools,
## or under tests one of their own.
static func startup_save_path() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--save="):
			return a.trim_prefix("--save=")
	return "user://test_startup.json" if _under_test() else "user://save.json"


static func _under_test() -> bool:
	var script: Script = Engine.get_main_loop().get_script()
	return script != null and script.resource_path.begins_with("res://tests/")


## Screens are designed 360 dp wide. Some Android phones add their own display
## scaling on top of the stretch (seen at 1.25x), which squeezed the layout to
## 288 dp; scale back so the narrow side is always the design width.
func fit_width() -> void:
	var root := get_tree().root
	var k := fitted_scale(root.get_visible_rect().size.x, root.content_scale_factor)
	if not is_equal_approx(k, root.content_scale_factor):
		print("ui: layout was %.0f dp wide; content scale %.3f -> %.3f" % [root.get_visible_rect().size.x, root.content_scale_factor, k])
		root.content_scale_factor = k


## The content scale that makes a layout `visible_w` dp wide (at scale `scale`) at least 360 dp.
static func fitted_scale(visible_w: float, scale: float) -> float:
	if visible_w <= 1.0 or visible_w >= 359.5:
		return scale
	return scale * visible_w / 360.0


## Switches to another save file (the guest's, or an account's).
func use_save(path: String) -> void:
	if backend is LocalBackend and (backend as LocalBackend).path == path:
		return
	var b := LocalBackend.new(path)
	b.load()
	backend = b
	backend_changed.emit()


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
