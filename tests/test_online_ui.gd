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
	Online.guest_token_path = "user://test_online_ui.cfg"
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
	Online.set_account("")
	Online.ticket_source = Callable()
	Online.guest_token_path = "user://online.cfg"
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


const SECRET_HEX := "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"


func _sign(uid: String, name: String, exp_in := 300) -> String:
	return load("res://tests/test_protocol.gd").sign_ticket(SECRET_HEX.hex_decode(), uid, name, int(Time.get_unix_time_from_system()) + exp_in)


func _account_cleanup() -> void:
	for f in ["user://online_42.cfg"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))


func test_signed_in_player_shows_account_name(t) -> void:
	_start_server()
	_account_cleanup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var asked := [0]
	Online.set_account("42")
	Online.ticket_source = func() -> String:
		asked[0] += 1
		await get_tree().process_frame
		return _sign("42", "Rahul_1")
	t.ok(Online.start(), "starts")
	Online.create("standard", "blitz_5_0", "white")     # as New game does
	t.ok(await _until(func(): return not Online.waiting_code.is_empty()), "the account gets a room")
	t.eq(Online.client.guest_id, "u:42", "playing as the account")
	t.eq(asked[0], 1, "one ticket was fetched")
	other.open(Online.test_url, Time.get_ticks_msec())
	await _until(func(): return other.is_online())
	other.join(Online.waiting_code)
	t.ok(await _until(func(): return not _last("start").is_empty()), "a friend joins")
	t.eq(_last("start").names[0], "Rahul_1", "the friend sees the username")
	Online.leave()
	await _until(func(): return srv.room_count() == 0)
	_stop_server()
	_account_cleanup()


func test_refused_ticket_plays_as_guest(t) -> void:
	_start_server()
	_account_cleanup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var statuses: Array = []
	var on_status := func(s): statuses.append(s)
	Online.status_changed.connect(on_status)
	Online.set_account("42")
	Online.ticket_source = func() -> String:
		return _sign("42", "Rahul_1", -60)
	t.ok(Online.start(), "starts")
	t.ok(await _until(func(): return "guest_fallback" in statuses), "the app says it fell back to guest")
	t.ok(await _until(func(): return Online.is_online()), "and still connects")
	t.ok(not Online.client.guest_id.begins_with("u:"), "as a guest")
	t.eq(Online.client.token_path, "user://test_online_ui.cfg", "with the guest identity")
	t.ok(Online.notice != "", "with a notice for the screens")
	var lobby: Node = load(Services.SCENES.online).instantiate()
	add_child(lobby)
	await get_tree().process_frame
	t.ok(_has_label(lobby, "Playing as a guest"), "the lobby says so")
	lobby.queue_free()
	Online.status_changed.disconnect(on_status)
	_stop_server()
	_account_cleanup()


func test_forgotten_account_token_fetches_a_ticket(t) -> void:
	_start_server()
	_account_cleanup()
	srv.ticket_secret = SECRET_HEX.hex_decode()
	var cf := ConfigFile.new()
	cf.set_value("guest", "token", "cd".repeat(32))     # the server restarted and forgot it
	cf.save("user://online_42.cfg")
	Online.set_account("42")
	Online.ticket_source = func() -> String:
		return _sign("42", "Rahul_1")
	Online.start()
	t.ok(await _until(func(): return Online.client.guest_id == "u:42", 6000), "the app notices and signs in with a ticket")
	_stop_server()
	_account_cleanup()
