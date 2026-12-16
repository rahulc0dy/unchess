extends Control
## Home: who you are, a big way into a game, your modes and today's quests.


var _toast_after_build := ""


func _ready() -> void:
	var p: Dictionary = Services.backend.profile()
	var content := UiKit.screen(self, "Home", {"tab": "menu", "header": _header(p)})
	if _toast_after_build != "":
		UiKit.toast(self, _toast_after_build)
		_toast_after_build = ""
	content.add_child(_hero())
	var rows: Array = []
	if Online.has_game():
		var g: Dictionary = Online.game
		var opp_name := str(g.names[1 - int(g.seat)])
		rows.append(UiKit.row(UiKit.icon("swords", 22, UiKit.FELT), "Back to your game with %s" % opp_name,
			"%s, online" % UiKit.mode_name(str(g.mode)), UiKit.chevron(), func():
				Services.play_online = true
				Services.goto("game"), "bold"))
	var last: MatchConfig = Services.last_config
	if last:
		var opp: Dictionary = last.players[1] if last.players[0].kind == "human" else last.players[0]
		var sub := "%s, %s against %s" % [UiKit.mode_name(last.mode) + (" chess" if last.mode == "standard" else ""),
			TimeControls.ALL[last.time_control].label, str(opp.name).to_lower() if opp.kind == "ai" else "a friend"]
		rows.append(UiKit.row(UiKit.icon("rotate-ccw", 22, UiKit.FELT), "Play again", sub, UiKit.chevron(), _play_again))
	rows.append(UiKit.row(UiKit.icon("users", 22, UiKit.FELT), "Play a friend online", "Share a code, play on two phones", UiKit.chevron(), func(): Services.goto("online")))
	content.add_child(UiKit.group(rows))
	if not Online.message.is_connected(_on_online_message):
		Online.message.connect(_on_online_message)
		Account.progress_changed.connect(_on_account_progress)
		Account.synced_from_other_device.connect(_on_synced_elsewhere)
	content.add_child(UiKit.section("Modes"))
	content.add_child(_modes(p))
	content.add_child(UiKit.section("Today", "Resets at midnight"))
	content.add_child(_today(p))
	# idempotent: claims at most once per day, also when the app stays open past midnight
	_claim_login.call_deferred()


func _on_synced_elsewhere() -> void:
	_toast_after_build = "Progress updated from your other device"


func _on_account_progress() -> void:
	_rebuild.call_deferred()


func on_back() -> void:
	get_tree().quit()


## A game found on the server after launch: show the way back to it.
func _on_online_message(m: Dictionary) -> void:
	if str(m.t) == "start" and is_inside_tree():
		get_tree().reload_current_scene.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_claim_login.call_deferred()


func _header(p: Dictionary) -> Control:
	var m := UiKit.margin(16, 10, 16, 6)
	var h := UiKit.hbox(12)
	m.add_child(h)
	var frame: Color = Cosmetics.colors(p.user_cosmetics.equipped.frame, "frame").get("frame", Color(0, 0, 0, 0))
	h.add_child(UiKit.avatar(46, frame, int(p.user.level)))
	var v := UiKit.vbox(4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	var name := UiKit.label(str(p.user.username), UiKit.TITLE, UiKit.INK, "bold")
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(name)
	var need := Economy.xp_to_next(int(p.user.level))
	var bar := UiKit.progress(int(p.user.xp), need, UiKit.FELT, 5)
	bar.custom_minimum_size.x = 110
	v.add_child(bar)
	v.add_child(UiKit.label("%s / %s XP" % [UiKit.format_int(int(p.user.xp)), UiKit.format_int(need)], UiKit.CAPTION, UiKit.MUTED))
	h.add_child(UiKit.wallet_view())
	return m


func _hero() -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UiKit.box(UiKit.FELT, 24, Color(0, 0, 0, 0), 0, 0, 0))
	p.custom_minimum_size = Vector2(0, 184)
	p.clip_contents = true
	var layer := Control.new()    # the knight art; takes no room
	p.add_child(layer)
	var knight := UiKit.piece_icon(Piece.make(Piece.KNIGHT, Piece.WHITE), 190, {"white": Color("#ffffff"), "white_outline": UiKit.FELT_DARK})
	knight.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	knight.offset_left = -186
	knight.offset_top = -150
	knight.offset_right = 4
	knight.offset_bottom = 40
	layer.add_child(knight)
	var m := UiKit.margin(20, 18, 20, 20)    # sizes the card, so the button never spills out
	p.add_child(m)
	var v := UiKit.vbox(6)
	m.add_child(v)
	v.add_child(UiKit.label("Play", 40, UiKit.SURFACE, "display"))
	v.add_child(UiKit.label("Against the computer\nor a friend", UiKit.BODY, Color(UiKit.SURFACE, 0.82)))
	v.add_child(UiKit.spacer(false))
	var h := UiKit.hbox(8)
	v.add_child(h)
	var start := UiKit.button("New game", func(): Services.goto("setup"), "light")
	start.custom_minimum_size.x = 120
	h.add_child(start)
	return p


func _play_again() -> void:
	var c := MatchConfig.from_dict(Services.last_config.to_dict())
	c.seed = randi()
	if not Services.backend.is_mode_unlocked(c.mode):
		Services.goto("setup")
		return
	Services.pending_config = c
	Services.goto("game")


func _modes(p: Dictionary) -> Control:
	var rows: Array = []
	for mode in ["standard", "dice", "uno"]:
		var unlocked: bool = Services.backend.is_mode_unlocked(mode)
		var r := int(p.user.elo[mode])
		var tier := Elo.tier(r)
		var trail: Control
		var sub := ""
		if unlocked:
			var th := UiKit.hbox(8)
			th.add_child(UiKit.label(str(r), UiKit.TITLE, UiKit.INK, "num"))
			th.add_child(UiKit.chevron())
			trail = th
			sub = tier
		else:
			trail = UiKit.icon("lock", 18, UiKit.FAINT)
			sub = "Unlocks at level %d" % Economy.mode_unlock_level(mode)
		var lead := UiKit.mode_icon(mode, 26, UiKit.INK if unlocked else UiKit.FAINT)
		var row := UiKit.row(lead, UiKit.mode_name(mode) + (" chess" if mode == "standard" else ""), sub, trail, func(): _open_mode(mode))
		if unlocked:
			var subl: Label = row.get_meta("text_box").get_child(1)
			subl.add_theme_color_override("font_color", UiKit.tier_color(tier))
		rows.append(row)
	return UiKit.group(rows)


func _open_mode(mode: String) -> void:
	if not Services.backend.is_mode_unlocked(mode):
		UiKit.toast(self, "Reach level %d to play %s" % [Economy.mode_unlock_level(mode), UiKit.mode_name(mode)])
		return
	Services.setup_mode = mode
	Services.goto("setup")


func _today(p: Dictionary) -> Control:
	var rows: Array = []
	var streak := int(p.login.streak)
	rows.append(UiKit.row(UiKit.icon("flame", 24, UiKit.COIN), "%d-day login streak" % streak,
		"Come back tomorrow for %d more coins" % Economy.DAILY_LOGIN))
	var q: Dictionary = Services.backend.quests()
	for quest in q.daily:
		var done: bool = quest.done
		var lead := UiKit.icon("badge-check" if done else "target", 24, UiKit.FELT if done else UiKit.MUTED)
		var sub := "Done" if done else "%d of %d" % [int(quest.progress), int(quest.target)]
		rows.append(UiKit.row(lead, str(quest.text), sub, UiKit.amount("coin", int(quest.coins), UiKit.BODY, "+"), func(): Services.goto("quests")))
	var all := UiKit.row(null, "All quests", "", UiKit.chevron(), func(): Services.goto("quests"))
	var tl: Label = all.get_meta("text_box").get_child(0)
	tl.add_theme_color_override("font_color", UiKit.FELT)
	rows.append(all)
	return UiKit.group(rows)


func _claim_login() -> void:
	var r: Dictionary = await Services.backend.claim_daily_login()
	if r.claimed:
		_rebuild()
		Services.sfx.play("reward")
		UiKit.toast(self, "Daily reward: %d coins. %d-day streak" % [r.coins, r.streak], "good")
		for a in r.achievements:
			UiKit.toast(self, "Trophy unlocked: " + a, "good")


func _rebuild() -> void:
	for c in get_children():
		c.queue_free()
	_ready()
