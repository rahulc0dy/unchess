extends Node
## Instantiates every screen headless and runs a few frames; any script error fails.

const SCREENS := ["menu", "setup", "quests", "achievements", "profile", "shop"]


func _use_test_save() -> void:
	var path := "user://test_smoke.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	Services.backend = LocalBackend.new(path)
	Services.backend.load()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _show(scene_key: String) -> Node:
	var inst: Node = load(Services.SCENES[scene_key]).instantiate()
	add_child(inst)
	await _frames(3)
	return inst


func test_scenes_instantiate(t) -> void:
	_use_test_save()
	for key in SCREENS:
		if not ResourceLoader.exists(Services.SCENES[key]):
			t.fail("missing scene " + key)
			continue
		var inst := await _show(key)
		t.ok(inst.get_child_count() > 0, key + " built")
		inst.queue_free()
		await _frames(1)


func test_game_screen_ai_vs_ai(t) -> void:
	_use_test_save()
	for mode in ["standard", "dice", "uno"]:
		var cfg := MatchConfig.new()
		cfg.mode = mode
		cfg.seed = 5
		cfg.time_control = "bullet_1_0"
		cfg.players = [{"kind": "ai", "name": "A", "difficulty": 1}, {"kind": "ai", "name": "B", "difficulty": 1}]
		cfg.rated = false
		Services.pending_config = cfg
		var inst := await _show("game")
		var start := Time.get_ticks_msec()
		while Time.get_ticks_msec() - start < 2500:
			await _frames(1)
		t.ok(inst.gm.move_log.size() >= 2, mode + ": AI moves played on screen")
		inst.queue_free()
		await _frames(2)


func test_game_screen_human_move(t) -> void:
	_use_test_save()
	var cfg := MatchConfig.new()
	cfg.mode = "uno"
	cfg.seed = 9
	cfg.players = [{"kind": "human", "name": "You", "difficulty": 1}, {"kind": "ai", "name": "CPU", "difficulty": 1}]
	Services.pending_config = cfg
	var inst := await _show("game")
	inst.board_view.move_requested.emit("e2e4")
	await _frames(2)
	t.eq(inst.gm.move_log[0].uci, "e2e4")
	inst.gm.submit(0, {"type": "resign"})
	await _frames(5)
	t.ok(inst.gm.over)
	inst.queue_free()
	await _frames(2)


func test_back_to_back_move_animations(t) -> void:
	var gm := GameMatch.create(MatchConfig.new())
	gm.start()
	var bv := BoardView.new()
	add_child(bv)
	bv.set_match(gm)
	bv.note_move("e2e4", Piece.make(Piece.PAWN, Piece.WHITE))
	await get_tree().create_timer(0.1).timeout
	bv.note_move("e7e5", Piece.make(Piece.PAWN, Piece.BLACK))
	for i in 20:
		await get_tree().create_timer(0.02).timeout
		if not bv._anim.is_empty() and not bv._anim.has("to"):
			t.fail("animation state lost its target: %s" % str(bv._anim))
			break
	bv.queue_free()


func test_menu_claims_login_each_day(t) -> void:
	_use_test_save()
	var now := [1_800_000_000]
	Services.backend.now_fn = func(): return now[0]
	var m := await _show("menu")
	await _frames(3)
	t.eq(int(Services.backend.data.login.streak), 1, "first day claimed")
	m.queue_free()
	now[0] += 86400   # app kept running into the next day
	m = await _show("menu")
	await _frames(3)
	t.eq(int(Services.backend.data.login.streak), 2, "next day claimed without relaunch")
	m.queue_free()
	await _frames(1)


# ---------------------------------------------------------------- touch scrolling
# Android sends touch events and Godot emulates mouse events from them
# (input_devices/pointing/emulate_mouse_from_touch), so these helpers send touches.

func _phone_window() -> Vector2i:
	var old := get_tree().root.size
	get_tree().root.size = Vector2i(720, 1280)   # 2x of the 360x640 design size
	await _frames(2)
	return old


func _screen_pos(c: Control, at := Vector2(0.5, 0.5)) -> Vector2:
	return get_tree().root.get_final_transform() * (c.get_global_rect().position + c.size * at)


func _touch(pos: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.position = pos
	e.pressed = pressed
	Input.parse_input_event(e)
	await _frames(1)


## Finger down on `c`, move by `dy` (or `dx`) window pixels in 10 steps, finger up.
func _drag(c: Control, dy: float, dx := 0.0) -> void:
	var p := _screen_pos(c)
	await _touch(p, true)
	for i in 10:
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.relative = Vector2(dx / 10.0, dy / 10.0)
		p += d.relative
		d.position = p
		Input.parse_input_event(d)
		await _frames(1)
	await _touch(p, false)
	await _frames(3)


func _tap(c: Control) -> void:
	var p := _screen_pos(c)
	await _touch(p, true)
	await _touch(p, false)
	await _frames(3)


## The innermost visible control matching `pred` whose subtree has a Label reading `text`.
func _find_with_label(n: Node, text: String, pred: Callable) -> Control:
	for c in n.get_children():
		var hit := _find_with_label(c, text, pred)
		if hit:
			return hit
	if n is Control and (n as Control).is_visible_in_tree() and pred.call(n) and _has_label(n, text):
		return n
	return null


func _has_label(n: Node, text: String) -> bool:
	if n is Label and (n as Label).text == text:
		return true
	if n is Button and (n as Button).text == text:
		return true
	for c in n.get_children():
		if _has_label(c, text):
			return true
	return false


func _first_group(n: Node) -> PanelContainer:
	for c in n.get_children():
		if c is PanelContainer and (c as Control).is_visible_in_tree():
			return c
		var hit := _first_group(c)
		if hit:
			return hit
	return null


func test_drag_on_content_scrolls_every_screen(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var targets := {
		"menu": "Standard chess", "quests": "", "achievements": "", "profile": "", "shop": "",
	}
	for key in targets:
		var inst: Control = await _show(key)
		await _frames(3)
		var sc: ScrollContainer = inst.get_meta("scroll")
		var target: Control
		if targets[key] != "":
			target = _find_with_label(sc, targets[key], func(c): return c.has_meta("text_box"))
		else:
			target = _first_group(sc)
		if not t.ok(target != null, key + ": found content to drag"):
			inst.queue_free()
			continue
		await _drag(target, -160)
		t.ok(sc.scroll_vertical > 40, "%s: dragging on %s scrolls the page (scroll %d)" % [key, target.get_class(), sc.scroll_vertical])
		t.ok(is_instance_valid(inst) and inst.is_inside_tree(), key + ": the drag did not open anything")
		inst.queue_free()
		await _frames(1)
	get_tree().root.size = old


func test_drag_on_setup_rows_and_tiles_does_not_tap(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var inst: Control = await _show("setup")
	var sc: ScrollContainer = inst.get_meta("scroll")
	var tile := _find_with_label(sc, "1+0", func(c): return c is Button)
	await _drag(tile, -120)
	t.ok(sc.scroll_vertical > 20, "dragging on a clock tile scrolls (scroll %d)" % sc.scroll_vertical)
	t.eq(inst.tc, "blitz_5_0", "dragging on a clock tile does not pick it")

	sc.scroll_vertical = 0
	await _frames(2)
	var row := _find_with_label(sc, "Medium computer", func(c): return c.has_meta("text_box"))
	await _drag(row, -120)
	t.ok(sc.scroll_vertical > 20, "dragging on an opponent row scrolls (scroll %d)" % sc.scroll_vertical)
	t.eq(inst.opponent, 0, "dragging on an opponent row does not pick it")

	# plain taps still work
	sc.scroll_vertical = 0
	await _frames(2)
	await _tap(_find_with_label(sc, "Medium computer", func(c): return c.has_meta("text_box")))
	t.eq(inst.opponent, 1, "tapping an opponent row picks it")
	await _tap(_find_with_label(inst.get_meta("scroll"), "1+0", func(c): return c is Button))
	t.eq(inst.tc, "bullet_1_0", "tapping a clock tile picks it")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old


func test_long_sheet_fits_and_scrolls(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	var s := UiKit.sheet(inst, "Long sheet")
	var rows: Array = []
	for i in 30:
		rows.append(UiKit.row(null, "Row %d" % i, "Detail"))
	s.body.add_child(UiKit.group(rows))
	await _frames(4)
	var vis := inst.get_viewport_rect()
	var panel: Control = s.root.get_child(1)
	t.ok(panel.get_global_rect().position.y >= vis.position.y, "sheet top stays on screen (top %d)" % panel.get_global_rect().position.y)
	var title := _find_with_label(s.root, "Long sheet", func(c): return c is Label)
	t.ok(title and title.get_global_rect().position.y >= 0, "sheet title is visible")
	var sc: ScrollContainer = _first_scroll(s.root)
	if t.ok(sc != null, "long sheet body scrolls"):
		await _drag(rows[3], -200)
		t.ok(sc.scroll_vertical > 40, "dragging the sheet scrolls it (scroll %d)" % sc.scroll_vertical)
	s.close.call()
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old


func _first_scroll(n: Node) -> ScrollContainer:
	for c in n.get_children():
		if c is ScrollContainer:
			return c
		var hit := _first_scroll(c)
		if hit:
			return hit
	return null


func test_drag_across_uno_hand_scrolls_without_playing(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var cfg := MatchConfig.new()
	cfg.mode = "uno"
	cfg.seed = 9
	cfg.players = [{"kind": "human", "name": "You", "difficulty": 1}, {"kind": "ai", "name": "CPU", "difficulty": 1}]
	Services.pending_config = cfg
	var inst: Control = await _show("game")
	await _frames(3)
	var hand: HBoxContainer = inst._hand
	var sc: ScrollContainer = hand.get_parent().get_parent()
	var before: int = inst.gm.mode.hands[0].size()
	t.ok(hand.size.x > sc.size.x, "the hand is wider than the screen")
	await _drag(hand.get_child(1), 0, -240)
	var end := int(sc.get_h_scroll_bar().max_value - sc.get_h_scroll_bar().page)
	t.ok(sc.scroll_horizontal > 0 and sc.scroll_horizontal >= end, "dragging across the cards scrolls the hand to its end (scroll %d of %d)" % [sc.scroll_horizontal, end])
	t.eq(inst.gm.mode.hands[0].size(), before, "no card was played by the drag")
	t.ok(inst.get_children().all(func(c): return not c.has_meta("dismiss")), "no picker sheet opened")
	inst.queue_free()
	await _frames(2)
	get_tree().root.size = old


## The board, clocks and hand must not move while a game is played: every
## refresh used to reflow the panel under the board and shift everything.
func test_game_layout_stays_still(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	for mode in ["standard", "dice", "uno"]:
		var cfg := MatchConfig.new()
		cfg.mode = mode
		cfg.seed = 5
		cfg.time_control = "bullet_1_0"
		cfg.rated = false
		cfg.players = [{"kind": "ai", "name": "A", "difficulty": 1}, {"kind": "ai", "name": "B", "difficulty": 1}]
		Services.pending_config = cfg
		var inst: Control = await _show("game")
		await _frames(3)
		var board_y := {}
		var mode_h := {}
		var stale := 0
		var start := Time.get_ticks_msec()
		while Time.get_ticks_msec() - start < 3500 and not inst.gm.over:
			await _frames(1)
			board_y[inst.board_view.global_position.y] = true
			mode_h[inst._mode_box.size.y] = true
			if mode == "uno" and inst._hand.get_child_count() != inst.gm.mode.hands[inst.viewer_seat()].size():
				stale += 1
		t.ok(inst.gm.move_log.size() >= 4, mode + ": several moves were played")
		t.eq(board_y.size(), 1, mode + ": the board never moved, positions seen: %s" % str(board_y.keys()))
		t.eq(mode_h.size(), 1, mode + ": the panel under the board kept its height, heights seen: %s" % str(mode_h.keys()))
		t.eq(stale, 0, mode + ": frames where the hand showed old and new cards together")
		if mode == "uno":
			# every effect at once must still fit without moving the board
			var u: UnoMode = inst.gm.mode
			var y: float = inst.board_view.global_position.y
			u.shield = [true, true]
			u.freeze = [{"type": Piece.QUEEN, "turns": 2}, {"type": Piece.ROOK, "turns": 2}]
			u.reverse_turns = 2
			u.storm = true
			inst._queue_refresh()
			await _frames(3)
			t.eq(inst.board_view.global_position.y, y, "uno: many effects at once don't move the board")
			var last_card: Control = inst._hand.get_child(inst._hand.get_child_count() - 1) if inst._hand.get_child_count() > 0 else null
			var vis := inst.get_viewport_rect()
			t.ok(last_card == null or last_card.get_global_rect().end.y <= vis.end.y + 0.5, "uno: the hand stays on screen")
		inst.queue_free()
		await _frames(2)
	get_tree().root.size = old


## Late in a game each side may have taken 15 pieces; the strips used to grow
## wider than the phone, pushing the board and clocks off the right edge.
func test_many_captures_keep_game_on_screen(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var cfg := MatchConfig.new()
	cfg.mode = "standard"
	cfg.players = [{"kind": "human", "name": "Player", "difficulty": 1}, {"kind": "ai", "name": "Easy computer", "difficulty": 0}]
	Services.pending_config = cfg
	var inst: Control = await _show("game")
	var all := {str(Piece.PAWN): 8, str(Piece.KNIGHT): 2, str(Piece.BISHOP): 2, str(Piece.ROOK): 2, str(Piece.QUEEN): 1}
	inst.gm.stats.seats[0].captured_types = all.duplicate()
	inst.gm.stats.seats[1].captured_types = all.duplicate()
	inst._queue_refresh()
	await _frames(4)
	var w := inst.get_viewport_rect().size.x
	var root: Control = inst.get_child(1)
	t.ok(root.size.x <= w + 0.5, "game screen is no wider than the phone (%d > %d)" % [root.size.x, w])
	var br: Rect2 = inst.board_view.get_global_rect()
	t.ok(br.position.x >= -0.5 and br.end.x <= w + 0.5, "board is fully on screen (%s)" % str(br))
	for slot in inst._strips:
		var cb: Rect2 = inst._strips[slot].clock_box.get_global_rect()
		t.ok(cb.end.x <= w + 0.5, "clock %d is fully on screen (%s)" % [slot, str(cb)])
	inst.queue_free()
	await _frames(2)
	get_tree().root.size = old


## Against a person the computer waits about a second before each move, so the
## move can be seen (it used to answer in a third of a second).
func test_computer_pauses_before_moving_against_a_person(t) -> void:
	_use_test_save()
	var cfg := MatchConfig.new()
	cfg.mode = "standard"
	cfg.seed = 3
	cfg.players = [{"kind": "human", "name": "You", "difficulty": 1}, {"kind": "ai", "name": "CPU", "difficulty": 1}]
	Services.pending_config = cfg
	var inst: Control = await _show("game")
	inst.board_view.move_requested.emit("e2e4")
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 700:
		await _frames(1)
	t.eq(inst.gm.move_log.size(), 1, "no reply yet after 0.7 s")
	while Time.get_ticks_msec() - start < 3000 and inst.gm.move_log.size() < 2:
		await _frames(1)
	t.eq(inst.gm.move_log.size(), 2, "the computer replied within 3 s")
	inst.queue_free()
	await _frames(2)


func test_no_clock_game_hides_clocks(t) -> void:
	_use_test_save()
	var cfg := MatchConfig.new()
	cfg.mode = "uno"
	cfg.time_control = "untimed"
	cfg.players = [{"kind": "human", "name": "You", "difficulty": 1}, {"kind": "ai", "name": "CPU", "difficulty": 1}]
	Services.pending_config = cfg
	var inst: Control = await _show("game")
	await _frames(3)
	for slot in inst._strips:
		t.ok(not inst._strips[slot].clock_box.visible, "clock %d hidden" % slot)
	inst.gm.tick(3600 * 1000)
	t.ok(not inst.gm.over, "an hour on move is fine")
	inst.queue_free()
	await _frames(2)
	_use_test_save()
	var setup: Control = await _show("setup")
	t.ok(_find_with_label(setup, "No clock", func(c): return c is Button) != null, "setup offers No clock")
	setup.queue_free()
	await _frames(1)


# ---------------------------------------------------------------- layout on phones

func _ancestor_panel(c: Node) -> PanelContainer:
	var n := c.get_parent()
	while n and not (n is PanelContainer):
		n = n.get_parent()
	return n


## Some Android phones add their own display scaling (seen at 1.25x), which left
## the screens 288 dp wide. The app scales back to the 360 dp design width.
## (Headless Godot ignores the content scale, so this checks the arithmetic.)
func test_layout_keeps_design_width_under_os_scaling(t) -> void:
	t.ok(is_equal_approx(Services.fitted_scale(288.0, 1.25), 1.0), "288 dp at 1.25x goes back to 1.0")
	t.ok(is_equal_approx(Services.fitted_scale(288.0, 1.0), 0.8), "288 dp at 1.0x shrinks to 0.8")
	t.ok(is_equal_approx(Services.fitted_scale(360.0, 1.0), 1.0), "360 dp is left alone")
	t.ok(is_equal_approx(Services.fitted_scale(451.0, 1.25), 1.25), "wider screens are left alone")
	t.ok(is_equal_approx(Services.fitted_scale(0.0, 1.0), 1.0), "no size yet: left alone")


func test_home_hero_fits_its_button(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var inst: Control = await _show("menu")
	var btn := _find_with_label(inst, "New game", func(c): return c is Button)
	if t.ok(btn != null, "hero has a New game button"):
		var card := _ancestor_panel(btn).get_global_rect()
		var r := btn.get_global_rect()
		t.ok(r.end.y <= card.end.y - 8.0, "button sits inside the hero card (button ends %.0f, card %.0f)" % [r.end.y, card.end.y])
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old


func test_quest_chain_titles_get_full_width(t) -> void:
	_use_test_save()
	var old := await _phone_window()
	var inst: Control = await _show("quests")
	var title: Label = _find_with_label(inst, "Fortune Favors the Bold", func(c): return c is Label)
	if t.ok(title != null, "locked chain is listed"):
		t.ok(title.get_line_count() == 1, "chain title stays on one line (lines %d)" % title.get_line_count())
		var card := _ancestor_panel(title).get_global_rect()
		t.ok(title.size.x >= card.size.x - 48.0, "title spans the card (%.0f of %.0f)" % [title.size.x, card.size.x])
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old


func _all_controls(n: Node, out: Array) -> Array:
	if n is Control:
		out.append(n)
	for c in n.get_children():
		_all_controls(c, out)
	return out


func test_toast_never_takes_touches(t) -> void:
	var host := Control.new()
	add_child(host)
	UiKit.toast(host, "Saved", "good")
	var blocking := _all_controls(host.get_child(0), []).filter(func(c): return c.mouse_filter != Control.MOUSE_FILTER_IGNORE)
	t.ok(blocking.is_empty(), "every part of a toast ignores input (%d don't)" % blocking.size())
	host.queue_free()
	await _frames(1)


# ---------------------------------------------------------------- account screens

const AccountTests := preload("res://tests/test_account.gd")
const FakeApi := preload("res://tests/fake_account_api.gd")
var _saved_account := {}


func _use_test_account() -> FakeApi:
	_use_test_save()
	_saved_account = {"api": Account.api, "provider": Account.provider, "cfg": Account.cfg_path, "guest": Account.guest_save,
		"prefix": Account.save_prefix, "backup": Account.backup_prefix}
	var api := FakeApi.new(Account)
	Account.api = api
	Account.provider = AccountTests.FakeSignIn.new()
	Account.cfg_path = "user://test_smoke_account.cfg"
	Account.guest_save = "user://test_smoke.json"
	Account.save_prefix = "user://test_smoke_save_"
	Account.backup_prefix = "user://test_smoke_backup_"
	Account.state = "signed_out"
	Account.uid = ""
	Account.username = ""
	Account.sync = null
	return api


func _end_test_account() -> void:
	while UiKit.close_top_sheet():
		pass
	Account.state = "signed_out"
	Account.uid = ""
	Account.sync = null
	Online.set_account("")
	Account.api = _saved_account.api
	Account.provider = _saved_account.provider
	Account.cfg_path = _saved_account.cfg
	Account.guest_save = _saved_account.guest
	Account.save_prefix = _saved_account.prefix
	Account.backup_prefix = _saved_account.backup
	for f in DirAccess.get_files_at("user://"):
		if f.begins_with("test_smoke"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://" + f))
	_use_test_save()


func _wait_for(cond: Callable, frames := 240) -> bool:
	for i in frames:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _tap_text(n: Node, text: String) -> bool:
	var c := _find_with_label(n, text, func(_c): return true)
	if c == null:
		return false
	await _tap(c)
	return true


func _first_line_edit(n: Node) -> LineEdit:
	if n is LineEdit and (n as LineEdit).is_visible_in_tree():
		return n
	for c in n.get_children():
		var e := _first_line_edit(c)
		if e:
			return e
	return null


func _top_sheet(host: Node) -> Node:
	for i in range(host.get_child_count() - 1, -1, -1):
		var c := host.get_child(i)
		if c.has_meta("dismiss") and not c.is_queued_for_deletion():
			return c
	return host


func test_profile_signed_out_shows_sign_in(t) -> void:
	_use_test_account()
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	t.ok(_has_label(inst, "Sign in with Google"), "the profile offers Google sign-in")
	t.ok(_has_label(inst, "Keep your progress on every phone"), "and says why")
	t.ok(_first_line_edit(inst) != null, "a guest can still edit their name")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old
	_end_test_account()


func test_sign_in_flow_screens(t) -> void:
	var api := _use_test_account()
	var uid := api.seed_save("g-alice", "x", AccountTests.new()._doc(500, 7))
	api.users[uid].username = null              # an account that never picked a name
	Services.backend.data.user.coins = 40      # this phone has progress too
	Services.backend.data.games.append(AccountTests.GAME.duplicate())
	Services.backend.save()
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	t.ok(await _tap_text(inst, "Sign in with Google"), "tap the sign-in card")
	t.ok(await _wait_for(func(): return _has_label(inst, "Choose your username")), "the username sheet opens")
	var edit := _first_line_edit(_top_sheet(inst))
	if t.ok(edit != null, "with a name field"):
		edit.text = "Rahul_1"
	t.ok(await _tap_text(inst, "Use this name"), "submit the name")
	t.ok(await _wait_for(func(): return _has_label(inst, "Which progress do you want?")), "then the progress choice")
	t.ok(_has_label(inst, "This account: level 7 · 500 coins"), "showing the account's progress")
	t.ok(_has_label(inst, "This phone: level 1 · 40 coins"), "and this phone's")
	t.ok(await _tap_text(inst, "Use account progress"), "pick the account's progress")
	t.ok(await _wait_for(func(): return Account.is_signed_in() and _has_label(inst, "Signed in with Google")), "the card shows the account")
	t.ok(_has_label(inst, "Rahul_1"), "with its name")
	t.eq(_first_line_edit(inst), null, "which can't be edited")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old
	_end_test_account()


func test_delete_needs_confirmation(t) -> void:
	var api := _use_test_account()
	await Account.sign_in()
	await Account.choose_username("Rahul_1")
	var uid := Account.uid
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	t.ok(await _tap_text(inst, "Signed in with Google"), "open the account sheet")
	t.ok(await _wait_for(func(): return _has_label(inst, "Sign out")), "it offers sign out")
	t.ok(await _tap_text(inst, "Delete account"), "tap delete")
	t.ok(await _wait_for(func(): return _has_label(inst, "Delete your account?")), "a confirmation comes first")
	t.ok(api.users.has(uid), "nothing deleted yet")
	var ok := _find_with_label(inst, "Delete account", func(c): return c is Button)
	if t.ok(ok != null, "with a Delete account button"):
		await _tap(ok)
	t.ok(await _wait_for(func(): return not api.users.has(uid)), "confirming deletes the account")
	t.ok(await _wait_for(func(): return _has_label(inst, "Sign in with Google")), "and the profile is a guest's again")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old
	_end_test_account()


func test_dismissing_username_sheet_signs_out(t) -> void:
	_use_test_account()
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	await _tap_text(inst, "Sign in with Google")
	t.ok(await _wait_for(func(): return _has_label(inst, "Choose your username")), "the username sheet opens")
	UiKit.close_top_sheet()                    # Android back, or a tap outside
	t.ok(await _wait_for(func(): return Account.state == "signed_out"), "backing out signs out")
	t.ok(await _wait_for(func(): return _has_label(inst, "Sign in with Google")), "and the card offers sign-in again")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old
	_end_test_account()


## Left Profile while choosing a username (switched tab): coming back offers
## to finish, instead of a card that does nothing.
func test_unfinished_sign_in_can_be_finished(t) -> void:
	_use_test_account()
	var old := await _phone_window()
	var inst: Control = await _show("profile")
	await _tap_text(inst, "Sign in with Google")
	t.ok(await _wait_for(func(): return _has_label(inst, "Choose your username")), "the username sheet opens")
	inst.queue_free()                          # left for another tab; the sheet goes with it
	await _frames(2)
	t.eq(Account.state, "needs_username", "still mid sign-in")
	inst = await _show("profile")
	t.ok(await _wait_for(func(): return _has_label(inst, "Finish signing in")), "Profile offers to finish")
	await _tap_text(inst, "Finish signing in")
	t.ok(await _wait_for(func(): return _has_label(inst, "Choose your username")), "and reopens the username step")
	inst.queue_free()
	await _frames(1)
	get_tree().root.size = old
	_end_test_account()


func test_home_refreshes_when_account_progress_arrives(t) -> void:
	_use_test_account()
	var inst: Control = await _show("menu")
	Services.backend.data.user.username = "Zed_9"      # as a pull writes it, quietly
	Account.synced_from_other_device.emit()
	Account.progress_changed.emit()
	t.ok(await _wait_for(func(): return _has_label(inst, "Zed_9")), "Home shows the account's progress")
	t.ok(await _wait_for(func(): return _has_label(inst, "Progress updated from your other device")), "and says where it came from")
	inst.queue_free()
	await _frames(1)
	_end_test_account()
