extends Node
## The online screens against a real server in this process: the lobby, joining
## by code, and a game played through the game screen.

var srv: MatchServer
var other: NetClient
var other_inbox: Array = []


func _start_server() -> void:
	var path := "user://test_online_ui.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	Services.backend = LocalBackend.new(path)
	Services.backend.load()
	srv = MatchServer.new()
	srv.listen(0, "127.0.0.1")
	Online.test_url = "ws://127.0.0.1:%d" % srv.port()
	Online.client.debug_build = true
	Online.client.token_path = "user://test_online_ui.cfg"
	other_inbox = []
	other = NetClient.new()
	other.debug_build = true
	other.name = "Alice"
	other.token_path = "user://test_online_ui_other.cfg"
	other.message.connect(func(m): other_inbox.append(m))


func _stop_server() -> void:
	Online.leave()
	Online.client.close()
	Online.client.forget_identity()
	Online.test_url = null
	Online.game = {}
	Online.waiting_code = ""
	Services.play_online = false
	other.close()
	other.forget_identity()
	srv.stop()


## Runs frames (polling the server and the second player) until cond() holds.
func _until(cond: Callable, ms := 4000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		var now := Time.get_ticks_msec()
		srv.poll(now)
		other.poll(now)
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _last(t: String) -> Dictionary:
	for i in range(other_inbox.size() - 1, -1, -1):
		if other_inbox[i].t == t:
			return other_inbox[i]
	return {}


func _has_label(n: Node, text: String) -> bool:
	for l in n.find_children("*", "Label", true, false):
		if (l as Label).text.contains(text):
			return true
	return false


func test_lobby_without_a_server_says_so(t) -> void:
	Online.test_url = ""
	var lobby: Node = load(Services.SCENES.online).instantiate()
	add_child(lobby)
	await get_tree().process_frame
	t.ok(_has_label(lobby, "isn't set up yet"), "explains that no server is configured")
	lobby.queue_free()
	Online.test_url = null
	await get_tree().process_frame


func test_join_by_code_and_play(t) -> void:
	_start_server()
	other.open(Online.test_url, Time.get_ticks_msec())
	await _until(func(): return other.is_online())
	other.create("standard", "blitz_5_0", "white")
	await _until(func(): return not _last("created").is_empty())
	var code: String = _last("created").code

	var lobby: Node = load(Services.SCENES.online).instantiate()
	add_child(lobby)
	t.ok(await _until(func(): return Online.is_online()), "the lobby connects")
	t.ok(_has_label(lobby, "Join a friend's game"))
	lobby._code_edit.text = code.to_lower() + "!"
	lobby._on_code_typed(lobby._code_edit.text)
	t.eq(lobby._code_edit.text, code, "typing is cleaned to the code alphabet")
	var join: Button = null
	for b in lobby.find_children("*", "Button", true, false):
		if b.has_meta("join"):
			join = b
	t.ok(join != null and not join.disabled, "Join is ready")
	join.pressed.emit()
	t.ok(await _until(func(): return get_tree().current_scene != null and get_tree().current_scene.scene_file_path == Services.SCENES.game), "the game opens")
	lobby.queue_free()
	var game: Node = get_tree().current_scene
	await _until(func(): return game.gm != null)
	t.ok(game.online, "in online mode")
	t.ok(game.gm is MirrorMatch)
	t.ok(game.board_view.flipped, "the joiner plays Black, from Black's side")
	t.ok(_has_label(game, "Alice"), "the opponent's name is shown")
	t.eq(game.gm.legal_moves().size(), 0, "White moves first")

	other.command({"type": "move", "uci": "e2e4"})
	t.ok(await _until(func(): return game.gm.move_log.size() == 1), "the opponent's move arrives")
	t.eq(game.gm.legal_moves().size(), 20, "now it's my move")
	game._on_move_requested("e7e5")
	t.ok(await _until(func(): return game.gm.move_log.size() == 2 and _last("update").get("view", {}).get("moves", []).size() == 2), "my move reaches the opponent")
	t.eq(game.gm.board.squares[Move.sq_from_name("e5")], Piece.make(Piece.PAWN, Piece.BLACK))

	other.close()
	t.ok(await _until(func(): return not game._opp_online), "a dropped opponent is shown")
	t.ok(await _until(func(): return _has_label(game, "Reconnecting")))
	Online.leave()
	t.ok(await _until(func(): return srv.room_count() == 0), "leaving ends the game on the server")
	get_tree().unload_current_scene()
	_stop_server()
	await get_tree().process_frame
