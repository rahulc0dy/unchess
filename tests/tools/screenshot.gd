extends SceneTree
## Dev tool: renders each screen with a demo profile and saves PNGs.
##   godot --path . --resolution 720x1280 -s tests/tools/screenshot.gd -- <out_dir> [account]
## With "account", only the sign-in screens (against an in-memory accounts service).

func _initialize() -> void:
	_run.call_deferred()


func _shot(name: String, out: String, wait := 0.6) -> void:
	await create_timer(wait).timeout
	await process_frame
	var img := root.get_texture().get_image()
	img.save_png(out.path_join(name + ".png"))
	print("saved ", name)


func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://shots"
	DirAccess.make_dir_recursive_absolute(out)
	var path := "user://screenshot_demo.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var b := LocalBackend.new(path)
	b.load()
	b.data.user.level = 12
	b.data.user.xp = 1400
	b.data.user.coins = 2450
	b.data.user.elo = {"standard": 1240, "uno": 1580, "dice": 980}
	b.data.user_cosmetics.owned.append("board_ocean")
	b.data.user_achievements["first_blood"] = 1800000000
	b.data.user_quests.daily[0].progress = 1
	b.save()
	var S = root.get_node("Services")
	S.backend = b
	var last := MatchConfig.new()
	last.mode = "standard"
	S.last_config = last
	if OS.get_cmdline_user_args().has("account"):
		await _account_shots(S, path, out)
		quit()
		return
	for key in ["menu", "setup", "quests", "achievements", "profile", "shop"]:
		change_scene_to_file(S.SCENES[key])
		await _shot(key, out)
	for mode in ["standard", "uno", "dice"]:
		var cfg := MatchConfig.new()
		cfg.mode = mode
		cfg.seed = 21
		cfg.players = [{"kind": "human", "name": "Player", "difficulty": 0}, {"kind": "ai", "name": "Computer (Easy)", "difficulty": 1}]
		S.pending_config = cfg
		change_scene_to_file(S.SCENES.game)
		await create_timer(0.5).timeout
		var gs = current_scene
		var gm: GameMatch = gs.gm
		# play a few human moves so the board is interesting
		for i in 6:
			if gm.over:
				break
			while gm.current_seat() != 0 and not gm.over:
				await create_timer(0.2).timeout
			if gm.awaiting() == "discard":
				gm.submit(0, {"type": "discard", "index": 0})
				continue
			var moves := gm.legal_moves()
			if moves.is_empty():
				break
			gm.submit(0, {"type": "move", "uci": Move.to_uci(moves[(i * 7) % moves.size()])})
			await create_timer(0.3).timeout
		while gm.current_seat() != 0 and not gm.over:
			await create_timer(0.2).timeout
		await _shot("game_" + mode, out, 0.8)
		gm.submit(0, {"type": "resign"})
		await _shot("results_" + mode, out, 1.0)
	quit()


## Profile signed out, the username and progress sheets, then signed in.
func _account_shots(S: Node, guest_path: String, out: String) -> void:
	var A: Node = root.get_node("Account")
	var api: AccountApi = load("res://tests/fake_account_api.gd").new(A)
	A.api = api
	A.provider = load("res://tests/test_account.gd").FakeSignIn.new()
	A.cfg_path = "user://screenshot_account.cfg"
	A.guest_save = guest_path
	A.save_prefix = "user://screenshot_save_"
	A.backup_prefix = "user://screenshot_backup_"
	var doc := LocalBackend._defaults()
	doc.erase("settings")
	doc.user.level = 7
	doc.user.coins = 500
	var uid: String = api.call("seed_save", "g-alice", "x", doc)
	api.get("users")[uid].username = null
	change_scene_to_file(S.SCENES.profile)
	await _shot("profile_signed_out", out)
	current_scene.call("_sign_in_tapped")
	await _shot("account_username", out)
	var edit: LineEdit = current_scene.find_children("*", "LineEdit", true, false).back()
	edit.text = "Rahul_1"
	_press("Use this name")
	await _shot("account_progress", out)
	_press("Use account progress")
	await _shot("profile_signed_in", out, 1.0)
	_press_row("Signed in with Google")
	await _shot("account_sheet", out)
	for f in DirAccess.get_files_at("user://"):
		if f.begins_with("screenshot_"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://" + f))


func _press(text: String) -> void:
	for b in current_scene.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree():
			(b as Button).pressed.emit()
			return
	push_error("no button " + text)


## Taps a UiKit row by its title (rows take taps through gui_input).
func _press_row(title: String) -> void:
	for l in current_scene.find_children("*", "Label", true, false):
		if (l as Label).text == title:
			var row: Control = l
			while row and not row.gui_input.has_connections():
				row = row.get_parent() as Control
			for pressed in [true, false]:
				var ev := InputEventMouseButton.new()
				ev.button_index = MOUSE_BUTTON_LEFT
				ev.pressed = pressed
				row.gui_input.emit(ev)
			return
	push_error("no row " + title)
