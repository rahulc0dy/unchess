class_name AccountSheets
extends RefCounted
## Sheets for the account: choosing a username, choosing which progress to keep,
## the account sheet (sign out, delete) and the debug-only dev sign-in. Each
## calls `done` with "" or an error code once its step is over; the screen then
## looks at Account.state for what comes next.

const ERRORS := {
	"no_network": "No internet connection",
	"google_error": "Google sign-in didn't work. Try again.",
	"unavailable": "Google sign-in isn't available on this device",
	"no_account": "Add a Google account to this phone, then try again.",
	"server_error": "Something went wrong. Try again.",
	"signups_paused": "New accounts are paused for today. Try again tomorrow.",
	"too_large": "Your progress is too large to save to your account.",
	"conflict": "Your account changed on another phone. Choose again.",
	"no_session": "Your sign-in expired. Sign in again.",
}
const USERNAME_ERRORS := {
	"username_taken": "That name is taken",
	"invalid_username": "Use 3–20 letters, digits or _",
	"reserved_username": "That name is reserved",
}
const WAKING_AFTER_S := 8.0


## The plain message for an error code; "" for ones the player caused (cancelled).
static func message(code: String) -> String:
	if code in ["", "cancelled", "busy"]:
		return ""
	return ERRORS.get(code, ERRORS.server_error)


## A "Connecting…" row with a spinner; after 8 s it explains that the free
## server may be waking up.
static func spinner_row(title := "Connecting…") -> Control:
	var spin := UiKit.icon("refresh-cw", 22, UiKit.FELT)
	spin.pivot_offset = Vector2(11, 11)
	var tw := spin.create_tween().set_loops()
	tw.tween_property(spin, "rotation", TAU, 0.9).from(0.0)
	var r := UiKit.row(spin, title, "The server is waking up. This can take up to a minute.")
	var sub: Label = r.get_meta("text_box").get_child(1)
	sub.visible = false
	Engine.get_main_loop().create_timer(WAKING_AFTER_S).timeout.connect(func():
		if is_instance_valid(sub):
			sub.visible = true)
	return r


static func username(host: Control, done: Callable) -> void:
	var s := UiKit.sheet(host, "Choose your username", func():
		await Account.cancel_sign_in()
		_tell(done, "cancelled"))
	var body: VBoxContainer = s.body
	body.add_child(UiKit.label("3–20 letters, digits or _. You can't change it later.", UiKit.SMALL, UiKit.MUTED, "text", true))
	var edit := LineEdit.new()
	edit.max_length = 20
	edit.placeholder_text = "Username"
	edit.custom_minimum_size.y = 48
	body.add_child(edit)
	var err := UiKit.label("", UiKit.SMALL, UiKit.DANGER, "text", true)
	err.visible = false
	body.add_child(err)
	var go := UiKit.button("Use this name", Callable(), "primary")
	var show_error := func(text: String):
		if is_instance_valid(err):
			err.text = text
			err.visible = text != ""
	body.add_child(go)
	var submit := func():
		var name := edit.text.strip_edges()
		if not RegEx.create_from_string("^[A-Za-z0-9_]{3,20}$").search(name):
			show_error.call(USERNAME_ERRORS.invalid_username)
			return
		go.disabled = true
		show_error.call("")
		var e: String = await Account.choose_username(name)
		if is_instance_valid(go):
			go.disabled = false
		if e == "" or Account.state == "signed_out":
			s.close.call()
			_tell(done, e)
		else:
			show_error.call(USERNAME_ERRORS.get(e, message(e)))
	go.pressed.connect(submit)
	edit.text_submitted.connect(func(_t): submit.call())


static func progress(host: Control, done: Callable) -> void:
	var c := Account.progress_choice()
	var s := UiKit.sheet(host, "Which progress do you want?", func():
		await Account.cancel_sign_in()
		_tell(done, "cancelled"))
	var body: VBoxContainer = s.body
	body.add_child(UiKit.group([
		UiKit.row(UiKit.icon("user-round", 22, UiKit.FELT), "This account: level %d · %s coins" % [int(c.account.level), UiKit.format_int(int(c.account.coins))]),
		UiKit.row(UiKit.icon("house", 22, UiKit.MUTED), "This phone: level %d · %s coins" % [int(c.phone.level), UiKit.format_int(int(c.phone.coins))]),
	]))
	var buttons: Array[Button] = []
	var choose := func(keep_phone: bool):
		for b in buttons:
			b.disabled = true
		var e: String = await Account.resolve_progress(keep_phone)
		if Account.state == "choose_progress":      # still choosing: offer it again
			s.close.call()
			progress(host, done)                     # with the account's newest numbers
			UiKit.toast(host, message(e), "info" if e == "conflict" else "bad")
			return
		s.close.call()
		_tell(done, e)
	buttons.append(UiKit.button("Use account progress", func(): choose.call(false), "primary"))
	buttons.append(UiKit.button("Keep this phone's progress", func(): choose.call(true)))
	body.add_child(buttons[0])
	body.add_child(buttons[1])
	body.add_child(UiKit.label("Replaces the account's progress. A copy stays on this phone.", UiKit.SMALL, UiKit.MUTED, "text", true))


## Sign out, or delete the account (after a confirmation). done gets
## "signed_out", "deleted" or an error code.
static func account(host: Control, done: Callable) -> void:
	var name := Account.username
	var s := UiKit.sheet(host, name)
	var out := UiKit.row(UiKit.icon("arrow-left-right", 22, UiKit.MUTED), "Sign out", "Progress stays on your account", null, func():
		s.close.call()
		await Account.sign_out()
		_tell(done, "signed_out"))
	var del := UiKit.row(UiKit.icon("x", 22, UiKit.DANGER), "Delete account", "", null, func():
		s.close.call()
		UiKit.confirm(host, "Delete your account?",
			"This permanently deletes %s and its progress on every phone. This phone goes back to guest progress." % name,
			"Delete account", func():
				var e: String = await Account.delete_account()
				_tell(done, "deleted" if e == "" else e), true))
	(del.get_meta("text_box").get_child(0) as Label).add_theme_color_override("font_color", UiKit.DANGER)
	s.body.add_child(UiKit.group([out, del]))


## Desktop debug builds: a name for the local accounts service (DEV_LOGIN=1).
static func dev_sign_in(host: Control, go: Callable) -> void:
	var s := UiKit.sheet(host, "Dev sign-in")
	var body: VBoxContainer = s.body
	body.add_child(UiKit.label("Debug builds only. Signs in to a local accounts service started with DEV_LOGIN=1.", UiKit.SMALL, UiKit.MUTED, "text", true))
	var edit := LineEdit.new()
	edit.placeholder_text = "Any name, e.g. alice"
	edit.custom_minimum_size.y = 48
	body.add_child(edit)
	body.add_child(UiKit.button("Sign in", func():
		if edit.text.strip_edges() == "":
			return
		s.close.call()
		go.call(edit.text.strip_edges()), "primary"))


## Reports a step's result, unless the screen that asked has gone meanwhile
## (it rebuilt itself, or the player moved on).
static func _tell(done: Callable, code: String) -> void:
	if done.is_valid():
		done.call(code)
