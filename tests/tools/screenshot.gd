extends SceneTree
## Dev tool: renders each screen with a demo profile and saves PNGs.
##   godot --path . --resolution 720x1280 -s tests/tools/screenshot.gd -- <out_dir>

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
