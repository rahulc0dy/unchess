extends Node
## Autoload "Online": the app's one connection to the game server, polled
## every frame, plus what the screens need to know about the current online
## game. Rules never run here; see MatchServer for the referee.

signal message(msg: Dictionary)
signal status_changed(status: String)

const SETTING := "online/server_url"
const DEV_URL_FILE := "user://online_server.cfg"   # debug builds only

var client := NetClient.new()
var waiting_code := ""          # our open room, while a friend hasn't joined
var waiting_expires_ms := 0
var game := {}                  # the last "start" message of a game in progress
var game_over := false
var opponent_online := true
var create_request := {}        # {mode, tc, color} from New game, sent once online
var _keep_alive := false        # a screen wants the connection open
var test_url = null             # tests point the app at their own server
var guest_token_path := "user://online.cfg"
## Signed-in players: the account id, and an awaitable returning a fresh
## ticket from the accounts service ("" when it can't). Set by Account.
var account_uid := ""
var ticket_source: Callable
var notice := ""                # shown by the online screens, e.g. "playing as a guest"
var _guest_fallback := false
var _ticket_pending := false
var _identity_gen := 0          # bumped when the identity changes: late tickets are dropped
var _pending_account: Variant = null   # a sign-in/out made mid-game, applied when it ends


func _ready() -> void:
	if Protocol.running_as_server():
		set_process(false)
		return
	client.message.connect(_on_message)
	client.status_changed.connect(func(s): status_changed.emit(s))
	client.ticket_refused.connect(_on_ticket_refused)
	client.welcomed.connect(_on_welcomed)
	# A returning player may have a game to get back to.
	if FileAccess.file_exists(client.token_path) and server_url() != "":
		start(false)


func _process(_delta: float) -> void:
	client.poll(Time.get_ticks_msec())


## The server address: the project setting, or (debug builds only) an address
## set in Profile for testing against a computer on the same network.
func server_url() -> String:
	if test_url is String:
		return test_url
	if OS.is_debug_build():
		var cf := ConfigFile.new()
		if cf.load(DEV_URL_FILE) == OK:
			var u := str(cf.get_value("server", "url", ""))
			if u != "":
				return u
	return str(ProjectSettings.get_setting(SETTING, ""))


func set_dev_url(u: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("server", "url", u.strip_edges())
	cf.save(DEV_URL_FILE)
	if client.status != "offline":
		client.close()
		start()


## Connects (if not already). False when no usable server address is set.
## Signed-in players connect as their account: with the game server's resume
## token when there is one, else with a fresh ticket from the accounts service.
func start(keep := true) -> bool:
	_keep_alive = _keep_alive or keep
	client.name = str(Services.backend.profile().user.username) if Services.backend else "Guest"
	var url := server_url()
	if not Protocol.url_allowed(url, client.debug_build):
		return client.open(url, Time.get_ticks_msec())    # refuses and records why
	if _ticket_pending:
		return true                                       # a ticket is on its way
	var as_account := account_uid != "" and not _guest_fallback
	client.expect_account = as_account
	var path := ("user://online_%s.cfg" % account_uid) if as_account else guest_token_path
	if client.token_path != path:
		client.close()
		client.token_path = path
	if as_account and not FileAccess.file_exists(path) and client.status == "offline":
		_open_with_ticket(url)
		return true
	return client.open(url, Time.get_ticks_msec())


## Signs the connection in or out of an account ("" = guest). Account calls this.
## A change made during a game waits until the game is over, so signing out
## (or a session rejected in the background) never abandons it.
func set_account(uid: String) -> void:
	if uid == account_uid and not _guest_fallback:
		_pending_account = null
		return
	if not game.is_empty():          # in a game, or still on its result
		_pending_account = uid
		return
	_apply_account(uid)


func _apply_account(uid: String) -> void:
	_pending_account = null
	account_uid = uid
	_guest_fallback = false
	notice = ""
	_identity_gen += 1
	# Rooms and games belong to the old identity.
	game = {}
	game_over = false
	waiting_code = ""
	create_request = {}
	client.clear_outbox()
	var was_on := client.status != "offline" or _ticket_pending
	_ticket_pending = false
	client.close()
	if was_on:
		start(_keep_alive)


func _apply_pending_account() -> void:
	if _pending_account != null and game.is_empty():
		_apply_account(str(_pending_account))


func _open_with_ticket(url: String) -> void:
	_ticket_pending = true
	var gen := _identity_gen
	status_changed.emit("connecting")
	var tk := ""
	if ticket_source.is_valid():
		tk = str(await ticket_source.call())
	if gen != _identity_gen:
		return                  # signed in or out meanwhile: this ticket is not ours to use
	_ticket_pending = false
	if tk == "":
		_fall_back_to_guest()
		return
	client.ticket = tk
	client.open(url, Time.get_ticks_msec())


## A signed-in player whose resume token the game server no longer knows (it
## restarted) is welcomed as a new guest: sign in again with a ticket instead.
func _on_welcomed(m: Dictionary) -> void:
	if account_uid != "" and not _guest_fallback and not str(m.get("id", "")).begins_with("u:"):
		client.close()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(client.token_path))
		_open_with_ticket(server_url())
		return
	var room := str(m.get("room", "none"))
	if room == "none":
		waiting_code = ""
		game = {}
	if room != "playing" and not create_request.is_empty():
		client.create(create_request.mode, create_request.tc, create_request.color)
	elif room == "none" and not _keep_alive:
		client.close()


func _on_ticket_refused() -> void:
	_fall_back_to_guest()


func _fall_back_to_guest() -> void:
	_guest_fallback = true
	_identity_gen += 1
	notice = "Playing as a guest: your account couldn't be confirmed."
	client.close()
	client.expect_account = false
	client.token_path = guest_token_path
	status_changed.emit("guest_fallback")
	client.open(server_url(), Time.get_ticks_msec())


## Disconnects unless there is a game or open room to keep (after giving the
## server a moment to act on anything just sent).
func release() -> void:
	_keep_alive = false
	if waiting_code == "" and not has_game() and create_request.is_empty():
		client.close_soon(Time.get_ticks_msec())


func has_game() -> bool:
	return not game.is_empty() and not game_over


func is_online() -> bool:
	return client.is_online()


## Asks for a room. create_request stays set until the server answers; when
## not online yet (or the connection drops) it is sent after the next welcome,
## so it goes out once, as the right identity.
func create(mode: String, tc: String, color: String) -> void:
	create_request = {"mode": mode, "tc": tc, "color": color}
	if client.is_online():
		client.create(mode, tc, color)


func join(code: String) -> void:
	client.join(code)


func cancel() -> void:
	client.send("cancel")
	waiting_code = ""


func command(cmd: Dictionary) -> void:
	client.command(cmd)


func rematch() -> void:
	client.send("rematch")


## Resigns a game in progress (the server does that) and leaves the room.
func leave() -> void:
	client.send("leave")
	game = {}
	game_over = false
	waiting_code = ""
	release()
	_apply_pending_account.call_deferred()


func _on_message(m: Dictionary) -> void:
	match str(m.t):
		"error":
			if str(m.get("code", "")) != "bad_ticket":     # that one is answered by playing as a guest
				create_request = {}
		"created":
			create_request = {}
			waiting_code = str(m.get("code", ""))
			waiting_expires_ms = Time.get_ticks_msec() + int(m.get("expires_in", 0))
		"start":
			create_request = {}
			waiting_code = ""
			game = m
			game_over = bool((m.get("view", {}) as Dictionary).get("over", false))
			opponent_online = bool(m.get("opponent_online", true))
		"update":
			if (m.get("view") is Dictionary) and bool(m.view.get("over", false)):
				game_over = true
		"presence":
			opponent_online = bool(m.get("online", true))
		"closed":
			waiting_code = ""
			if str(m.get("reason", "")) != "opponent_left":
				game = {}
			_apply_pending_account.call_deferred()
	message.emit(m)
