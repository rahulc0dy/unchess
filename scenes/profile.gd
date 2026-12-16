extends Control
## Profile: identity, level, title, ratings, lifetime stats, recent games and settings.

const CREDITS := [
	["Nunito typeface", "The Nunito Project Authors, SIL Open Font License 1.1"],
	["DejaVu Sans (fallback font)", "DejaVu fonts licence (Bitstream Vera)"],
	["Chessnut pieces", "Alexis Luengas, Apache License 2.0"],
	["Lucide icons", "Lucide contributors, ISC License"],
	["Godot Engine", "MIT License"],
]


func _ready() -> void:
	var p: Dictionary = Services.backend.profile()
	var content := UiKit.screen(self, "Profile", {"tab": "profile", "wallet": true})
	content.add_child(_identity(p))

	content.add_child(UiKit.section("Ratings"))
	var rows: Array = []
	for mode in ["standard", "dice", "uno"]:
		var r := int(p.user.elo[mode])
		var tier := Elo.tier(r)
		var row := UiKit.row(UiKit.mode_icon(mode, 24), UiKit.mode_name(mode) + (" chess" if mode == "standard" else ""), tier, UiKit.label(str(r), UiKit.TITLE, UiKit.INK, "num"))
		var sub: Label = row.get_meta("text_box").get_child(1)
		sub.add_theme_color_override("font_color", UiKit.tier_color(tier))
		rows.append(row)
	content.add_child(UiKit.group(rows))

	var life: Dictionary = p.lifetime
	content.add_child(UiKit.section("Stats"))
	rows = []
	for kv in [
		["Games played", int(life.games)], ["Won, lost, drawn", "%d, %d, %d" % [int(life.wins), int(life.losses), int(life.draws)]],
		["Best win streak", int(life.best_streak)], ["Pieces captured", int(life.captures)], ["Pawns promoted", int(life.promotions)],
		["Cards played", int(life.cards_played)], ["Quests completed", int(life.quests_completed)],
	]:
		rows.append(_kv(kv[0], str(kv[1])))
	content.add_child(UiKit.group(rows))

	content.add_child(UiKit.section("Recent games"))
	if p.games.is_empty():
		content.add_child(UiKit.label("Your rated games will show up here.", UiKit.BODY, UiKit.MUTED, "text", true))
	else:
		rows = []
		var recent: Array = p.games.duplicate()
		recent.reverse()
		for g in recent.slice(0, 10):
			rows.append(_game_row(g))
		content.add_child(UiKit.group(rows))

	content.add_child(UiKit.section("Settings"))
	var sfx: Sfx = Services.sfx
	var sound := UiKit.Switch.new(sfx.sound_on)
	sound.toggled.connect(func(on): sfx.set_sound(on))
	var buzz := UiKit.Switch.new(sfx.haptics_on)
	buzz.toggled.connect(func(on): sfx.set_haptics(on))
	var dev := UiKit.Switch.new(bool(p.settings.dev_unlock_all))
	dev.toggled.connect(func(on): Services.backend.set_dev_unlock_all(on))
	var reset := UiKit.row(UiKit.icon("rotate-ccw", 22, UiKit.DANGER), "Reset progress", "", null, _confirm_reset)
	(reset.get_meta("text_box").get_child(0) as Label).add_theme_color_override("font_color", UiKit.DANGER)
	var settings_rows: Array = [
		UiKit.row(UiKit.icon("volume-2", 22, UiKit.MUTED), "Sound", "", sound),
		UiKit.row(UiKit.icon("zap", 22, UiKit.MUTED), "Vibration", "", buzz),
		UiKit.row(UiKit.icon("settings", 22, UiKit.MUTED), "Unlock all modes", "For testing", dev),
	]
	if OS.is_debug_build():
		var url := Online.server_url()
		settings_rows.append(UiKit.row(UiKit.icon("swords", 22, UiKit.MUTED), "Online server", url if url != "" else "Not set (debug builds only)", UiKit.chevron(), _edit_server))
	settings_rows.append(UiKit.row(UiKit.icon("badge-check", 22, UiKit.MUTED), "Open-source credits", "", UiKit.chevron(), _credits))
	settings_rows.append(reset)
	content.add_child(UiKit.group(settings_rows))


## Debug builds: point the app at a test server, e.g. ws://192.168.1.20:8787
## on your own network. Release builds use the address set in the project.
func _edit_server() -> void:
	var s := UiKit.sheet(self, "Online server")
	var body: VBoxContainer = s.body
	body.add_child(UiKit.label("For testing. Use wss:// for a server on the internet, or ws:// with a local network address such as ws://192.168.1.20:8787.", UiKit.SMALL, UiKit.MUTED, "text", true))
	var edit := LineEdit.new()
	edit.text = Online.server_url()
	edit.placeholder_text = "wss://your-server.example.com"
	edit.custom_minimum_size.y = 48
	body.add_child(edit)
	var err := UiKit.label("", UiKit.SMALL, UiKit.DANGER, "text", true)
	body.add_child(err)
	body.add_child(UiKit.button("Save", func():
		var u := edit.text.strip_edges()
		if u != "" and not Protocol.url_allowed(u, true):
			err.text = "Use wss://, or ws:// with localhost or a local network address."
			return
		Online.set_dev_url(u)
		s.close.call()
		get_tree().reload_current_scene.call_deferred(), "primary"))


func _identity(p: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 14, UiKit.LINE, 1, 18, 18))
	var v := UiKit.vbox(10)
	panel.add_child(v)
	var h := UiKit.hbox(14)
	v.add_child(h)
	var frame: Color = Cosmetics.colors(p.user_cosmetics.equipped.frame, "frame").get("frame", Color(0, 0, 0, 0))
	h.add_child(UiKit.avatar(72, frame))
	var iv := UiKit.vbox(6)
	iv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	iv.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(iv)
	var name_edit := LineEdit.new()
	name_edit.text = p.user.username
	name_edit.max_length = 20
	name_edit.placeholder_text = "Your name"
	name_edit.add_theme_font_override("font", UiKit.font("bold"))
	name_edit.add_theme_font_size_override("font_size", UiKit.TITLE)
	name_edit.text_submitted.connect(func(t):
		Services.backend.set_username(t)
		name_edit.release_focus()
		UiKit.toast(self, "Name saved", "good"))
	name_edit.focus_exited.connect(func(): Services.backend.set_username(name_edit.text))
	iv.add_child(name_edit)
	var title: String = p.user.title
	var tb := UiKit.button(title if title != "" else "Choose a title", _pick_title, "ghost", "crown")
	tb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	tb.custom_minimum_size.y = 32
	iv.add_child(tb)

	var lh := UiKit.hbox(8)
	v.add_child(lh)
	lh.add_child(UiKit.label("Level", UiKit.BODY, UiKit.MUTED, "medium"))
	lh.add_child(UiKit.label(str(int(p.user.level)), UiKit.H2, UiKit.INK, "display"))
	lh.add_child(UiKit.spacer())
	var need := Economy.xp_to_next(int(p.user.level))
	var xl := UiKit.label("%s / %s XP" % [UiKit.format_int(int(p.user.xp)), UiKit.format_int(need)], UiKit.SMALL, UiKit.MUTED, "num")
	xl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lh.add_child(xl)
	v.add_child(UiKit.progress(int(p.user.xp), need, UiKit.FELT, 8))
	if not p.user.badges.is_empty():
		var names: Array = p.user.badges.map(func(b): return str(b).trim_prefix("badge_").capitalize())
		v.add_child(UiKit.label("Badges: " + ", ".join(names), UiKit.SMALL, UiKit.GEM, "medium", true))
	return panel


func _kv(k: String, value: String) -> Control:
	var m := UiKit.margin(16, 12, 16, 12)
	var h := UiKit.hbox(8)
	m.add_child(h)
	var kl := UiKit.label(k, UiKit.BODY, UiKit.MUTED)
	kl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(kl)
	h.add_child(UiKit.label(value, UiKit.BODY, UiKit.INK, "num"))
	return m


func _game_row(g: Dictionary) -> Control:
	var outcome := str(g.outcome)
	var col := UiKit.FELT if outcome == "win" else (UiKit.DANGER if outcome == "loss" else UiKit.MUTED)
	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(34, 34)
	badge.add_theme_stylebox_override("panel", UiKit.box(Color(col, 0.14), 99, Color(0, 0, 0, 0), 0, 0, 0))
	var letter := UiKit.label({"win": "W", "loss": "L"}.get(outcome, "D"), UiKit.BODY, col, "display")
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.add_child(letter)
	var verb: String = {"win": "Won", "loss": "Lost"}.get(outcome, "Drew")
	var reason := str(g.get("reason", ""))
	var reason_text: String = {"checkmate": "by checkmate", "timeout": "on time", "resign": "by resignation", "agreement": "by agreement",
		"stalemate": "by stalemate", "threefold": "by repetition", "fifty": "by the 50-move rule", "insufficient": "on material"}.get(reason, "")
	var tc: String = TimeControls.ALL.get(g.time_control, {"label": str(g.time_control)}).label
	return UiKit.row(badge, "%s %s" % [verb, reason_text], "%s, %s" % [UiKit.mode_name(g.mode), tc], UiKit.label(str(int(g.elo_after)), UiKit.BODY, UiKit.INK, "num"))


func _pick_title() -> void:
	var p: Dictionary = Services.backend.profile()
	var s := UiKit.sheet(self, "Title")
	if p.user.titles.is_empty():
		s.body.add_child(UiKit.label("Earn titles from story quests and trophies.", UiKit.BODY, UiKit.MUTED, "text", true))
		return
	var rows: Array = []
	for t in [""] + Array(p.user.titles):
		var on: bool = str(t) == str(p.user.title)
		var trail: Control = UiKit.icon("check", 20, UiKit.FELT) if on else null
		rows.append(UiKit.row(null, "No title" if t == "" else str(t), "", trail, func():
			Services.backend.set_title(str(t))
			s.close.call()
			_reload()))
	s.body.add_child(UiKit.group(rows))


func _credits() -> void:
	var s := UiKit.sheet(self, "Open-source credits")
	var rows: Array = []
	for c in CREDITS:
		rows.append(UiKit.row(null, c[0], c[1]))
	s.body.add_child(UiKit.group(rows))
	s.body.add_child(UiKit.label("Sounds are generated by the game itself.", UiKit.SMALL, UiKit.MUTED, "text", true))


func _confirm_reset() -> void:
	UiKit.confirm(self, "Reset all progress?", "This erases your level, coins, quests, trophies and ratings on this phone. It can't be undone.",
		"Erase progress", func():
			Services.backend.reset_progress()
			_reload(), true)


func _reload() -> void:
	for c in get_children():
		c.queue_free()
	_ready()
