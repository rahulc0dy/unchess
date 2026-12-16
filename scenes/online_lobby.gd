extends Control
## Play a friend online: show your game code while you wait, or type a
## friend's code to join. The game screen takes over when the server starts it.

const ERRORS := {
	"no_such_game": "No game with that code. Check it with your friend and try again.",
	"own_game": "That's your own code. Send it to a friend instead.",
	"too_many_attempts": "Too many wrong codes. Wait a minute, then try again.",
	"in_game": "Finish your current online game first.",
	"busy": "The game server is busy. Try again in a moment.",
	"update_required": "Update the app to play online.",
	"replaced": "You opened online play on another device.",
	"bad_request": "Something went wrong. Try again.",
	"insecure_url": "The server address must start with wss:// (a secure connection).",
}

var _error := ""
var _code_edit: LineEdit
var _typed := ""


func _ready() -> void:
	Online.message.connect(_on_message)
	Online.status_changed.connect(func(_s): _build())
	if Online.server_url() != "" and not Online.start():
		_error = ERRORS.insecure_url
	_build()


func on_back() -> void:
	_go_home()


func _go_home() -> void:
	if Online.waiting_code != "":
		Online.cancel()
	Online.release()
	Services.goto("menu")


func _build() -> void:
	UiKit.clear(self)
	var content := UiKit.screen(self, "Play a friend", {"back": _go_home})
	if Online.has_game():
		Services.play_online = true
		Services.goto("game")
		return
	if Online.server_url() == "":
		content.add_child(_notice("cloud-fog", "Online play isn't set up yet",
			"This build has no game server address." + (" Set one in Profile, under Online server." if OS.is_debug_build() else "")))
		return
	if not Online.is_online():
		var stuck := Online.client.status == "connecting" and Online.client.last_error == "" and _error == ""
		content.add_child(_notice("refresh-cw", "Connecting to the game server" if stuck else "Can't reach the game server",
			"This takes a moment." if stuck else "Check your internet connection. We'll keep trying."))
	if _error != "":
		content.add_child(UiKit.label(_error, UiKit.BODY, UiKit.DANGER, "medium", true))
	if Online.notice != "":
		content.add_child(UiKit.label(Online.notice, UiKit.SMALL, UiKit.MUTED, "medium", true))
	if Online.waiting_code != "" or not Online.create_request.is_empty():
		_build_invite(content)
	else:
		_build_join(content)
	var note := UiKit.label("Friend games are unrated for now: no rating change, coins or XP.", UiKit.SMALL, UiKit.MUTED, "text", true)
	content.add_child(note)


func _notice(icon_name: String, title: String, text: String) -> Control:
	return UiKit.group([UiKit.row(UiKit.icon(icon_name, 24, UiKit.MUTED), title, text)])


func _build_invite(content: VBoxContainer) -> void:
	content.add_child(UiKit.section("Your game code"))
	var code := Online.waiting_code
	var tiles := UiKit.hbox(6)
	tiles.alignment = BoxContainer.ALIGNMENT_CENTER
	for i in Protocol.CODE_LENGTH:
		var p := PanelContainer.new()
		p.custom_minimum_size = Vector2(44, 56)
		p.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 10, UiKit.LINE, 1, 0, 0))
		var l := UiKit.label(code[i] if i < code.length() else "", UiKit.H1, UiKit.INK, "display")
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.add_child(l)
		tiles.add_child(p)
	content.add_child(tiles)
	if code == "":
		content.add_child(UiKit.label("Getting a code…", UiKit.BODY, UiKit.MUTED))
		return
	content.add_child(UiKit.label("Send this code to your friend. They enter it under Play a friend. It works for 10 minutes.", UiKit.BODY, UiKit.MUTED, "text", true))
	var copy := UiKit.button("Copy code", func():
		DisplayServer.clipboard_set(code)
		UiKit.toast(self, "Code copied", "good"), "primary", "copy")
	content.add_child(copy)
	content.add_child(UiKit.group([UiKit.row(UiKit.icon("hourglass", 22, UiKit.FELT), "Waiting for your friend", "The game starts as soon as they join.")]))
	content.add_child(UiKit.button("Cancel invite", func():
		Online.cancel()
		_build(), "ghost"))


func _build_join(content: VBoxContainer) -> void:
	content.add_child(UiKit.section("Join a friend's game"))
	var h := UiKit.hbox(8)
	content.add_child(h)
	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "6-letter code"
	_code_edit.max_length = Protocol.CODE_LENGTH
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.custom_minimum_size.y = 48
	_code_edit.add_theme_font_override("font", UiKit.font("bold"))
	_code_edit.add_theme_font_size_override("font_size", UiKit.TITLE)
	_code_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	_code_edit.text = _typed
	_code_edit.text_changed.connect(_on_code_typed)
	_code_edit.text_submitted.connect(func(_t): _join())
	h.add_child(_code_edit)
	var join := UiKit.button("Join", _join, "primary")
	join.custom_minimum_size = Vector2(88, 48)
	join.disabled = not (Online.is_online() and Protocol.valid_code(_typed))
	join.set_meta("join", true)
	h.add_child(join)
	content.add_child(UiKit.section("Invite a friend"))
	content.add_child(UiKit.group([UiKit.row(UiKit.icon("users", 24, UiKit.FELT), "Create a game",
		"Pick the mode and clock, then share a code", UiKit.chevron(), func():
			Services.setup_online = true
			Services.goto("setup"))]))


## Keeps only code letters, upper-cased, and enables Join when complete.
func _on_code_typed(text: String) -> void:
	var clean := ""
	for ch in text.to_upper():
		if Protocol.CODE_ALPHABET.contains(ch):
			clean += ch
	clean = clean.left(Protocol.CODE_LENGTH)
	_typed = clean
	if clean != text:
		var caret := _code_edit.caret_column
		_code_edit.text = clean
		_code_edit.caret_column = mini(caret, clean.length())
	for b in find_children("*", "Button", true, false):
		if b.has_meta("join"):
			(b as Button).disabled = not (Online.is_online() and Protocol.valid_code(clean))


func _join() -> void:
	if not Protocol.valid_code(_typed) or not Online.is_online():
		return
	_error = ""
	Online.join(_typed)


func _on_message(m: Dictionary) -> void:
	match str(m.t):
		"start":
			Services.play_online = true
			Services.goto("game")
		"error":
			_error = ERRORS.get(str(m.get("code", "")), ERRORS.bad_request)
			_build()
		"created":
			_error = ""
			_build()
		"closed":
			if str(m.get("reason", "")) == "expired":
				_error = "Your code expired. Create a new game to get another."
			_build()
