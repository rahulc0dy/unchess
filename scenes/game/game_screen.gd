extends Control
## Game screen (portrait). Owns one GameMatch, one AIController per computer
## seat, and turns taps into match commands. All rules live in GameMatch.
## Online, the match is a MirrorMatch: the server plays the rules and this
## screen shows its views and sends the player's commands.

const REASONS := {
	"checkmate": "by checkmate", "stalemate": "by stalemate", "fifty": "by the 50-move rule",
	"threefold": "by threefold repetition", "insufficient": "by insufficient material",
	"timeout": "on time", "resign": "by resignation", "agreement": "by agreement",
	"abandoned": "because a player left the game", "aborted": "before both players moved",
}
const SERVER_ERRORS := {
	"not_your_turn": "Wait for your turn",
	"no_game": "This game has ended",
	"too_many_draw_offers": "You've offered enough draws this game",
}
const MODE_MIN_HEIGHT := {"standard": 20.0, "dice": 72.0, "uno": 136.0}   # uno: pill row 28 + 8 + hand 100
const PILL_ROW_HEIGHT := 28.0

var cfg: MatchConfig
var gm: GameMatch
var board_view: BoardView
var human_seats: Array[int] = []
var local_2p := false
var _ms_acc := 0.0
var _strips := {}          # slot -> {panel, name, sub, clock_box, clock, seat}
var _status: Label
var _moves_box: HBoxContainer
var _moves_scroll: ScrollContainer
var _moves_shown := 0
var _mode_box: VBoxContainer
var _dice: DiceView
var _dice_text: Label
var _dice_sub: Label
var _effects: HBoxContainer
var _hand: HBoxContainer
var _pending_card := -1
var _curtain: Control
var _curtain_label: Label
var _results_open := false
var _refresh_queued := false
var _dice_anim := 0.0
var _flash := {}           # {text, color, until}
var online := false
var _opp_online := true
var _opp_left := false
var _rematch_offered := false
var _rematch_btn: Button


func _ready() -> void:
	if Services.play_online and Protocol.valid_start(Online.game):
		_ready_online(Online.game)
		return
	Services.play_online = false
	cfg = Services.pending_config if Services.pending_config else Services.default_config()
	Services.last_config = cfg
	gm = GameMatch.create(cfg)
	gm.event.connect(_on_event)
	human_seats = cfg.human_seats()
	local_2p = human_seats.size() == 2
	for seat in 2:
		var pl: Dictionary = cfg.players[seat]
		if pl.kind == "ai":
			var ai := AIController.new()
			add_child(ai)
			ai.setup(gm, seat, int(pl.difficulty))
			if not human_seats.is_empty():
				ai.pace_for_people()
	_build()
	gm.start()
	_refresh()
	get_viewport().size_changed.connect(_layout_board)


func _ready_online(start: Dictionary) -> void:
	online = true
	var seat := int(start.seat)
	cfg = MatchConfig.new()
	cfg.mode = str(start.mode)
	cfg.time_control = str(start.tc)
	cfg.rated = false
	cfg.players = []
	for s in 2:
		cfg.players.append({"kind": "human" if s == seat else "remote", "name": str(start.names[s]), "difficulty": 0})
	var m := MirrorMatch.for_seat(cfg, seat)
	m.sender = Online.command
	gm = m
	gm.event.connect(_on_event)
	human_seats = [seat]
	_opp_online = bool(start.get("opponent_online", true))
	_rematch_offered = bool(start.get("rematch", false))
	Online.message.connect(_on_online_message)
	Online.status_changed.connect(_on_online_status)
	_build()
	m.apply(start.view, [])
	_refresh()
	get_viewport().size_changed.connect(_layout_board)
	if gm.over:
		_show_results.call_deferred()


func _on_online_message(msg: Dictionary) -> void:
	var m := gm as MirrorMatch
	match str(msg.t):
		"update":
			if msg.get("view") is Dictionary and msg.get("events", []) is Array:
				m.apply(msg.view, msg.events)
				_queue_refresh()
		"rejected":
			m.reject(str(msg.get("error", "")))
		"presence":
			_opp_online = bool(msg.get("online", true))
			var opp := _seat_name(1 - m.my_seat)
			_toast(("%s is back" % opp) if _opp_online else ("%s lost connection" % opp),
				UiKit.FELT if _opp_online else UiKit.MUTED)
		"rematch_offered":
			_rematch_offered = true
			_toast("%s wants a rematch" % _seat_name(1 - m.my_seat), UiKit.FELT)
			_update_rematch_button()
		"start":
			# a rematch, or this game again after reconnecting
			Services.play_online = true
			UiKit.close_top_sheet()
			get_tree().reload_current_scene.call_deferred()
		"closed":
			if str(msg.get("reason", "")) == "opponent_left":
				_opp_left = true
				if gm.over:
					_toast("%s left" % _seat_name(1 - m.my_seat), UiKit.MUTED)
				_update_rematch_button()
		"error":
			if str(msg.get("code", "")) == "replaced":
				_toast("You opened this game on another device", UiKit.DANGER)


func _on_online_status(status: String) -> void:
	if status == "connecting" and not gm.over:
		_toast("Reconnecting…", UiKit.MUTED)
	elif status == "guest_fallback":
		_toast(Online.notice, UiKit.MUTED)


func _update_rematch_button() -> void:
	if not is_instance_valid(_rematch_btn):
		return
	if _opp_left:
		_rematch_btn.text = "Opponent left"
		_rematch_btn.disabled = true
	elif _rematch_btn.disabled:
		_rematch_btn.text = "Waiting for %s" % _seat_name(1 - human_seats[0])
	elif _rematch_offered:
		_rematch_btn.text = "Accept rematch"


func _leave_online() -> void:
	Online.leave()
	Services.play_online = false
	Services.goto("menu")


func viewer_seat() -> int:
	if local_2p:
		return gm.current_seat()
	return human_seats[0] if not human_seats.is_empty() else 0


func on_back() -> void:
	_leave()


func _process(delta: float) -> void:
	if gm == null or gm.over:
		return
	if _curtain and _curtain.visible:
		return   # local 2-player hand-over: clocks pause until the next player is ready
	_ms_acc += delta * 1000.0
	var whole := int(_ms_acc)
	_ms_acc -= whole
	gm.tick(whole)
	_update_clocks()
	if _dice_anim > 0.0:
		_dice_anim -= delta
		if _dice_anim <= 0.0:
			_dice.rolling = false
			_refresh_mode_panel()
	if not _flash.is_empty() and Time.get_ticks_msec() > int(_flash.until):
		_flash = {}
		_queue_refresh()


# ---------------------------------------------------------------- layout

func _build() -> void:
	theme = UiKit.make_theme()
	var bg := ColorRect.new()
	bg.color = UiKit.PAPER
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var root := UiKit.vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var ins := UiKit.safe_insets()
	root.add_child(UiKit.gap(ins.x))

	# top bar: leave, mode + clock type, draw, resign
	var top := UiKit.margin(6, 4, 6, 0)
	top.custom_minimum_size = Vector2(0, 52)
	root.add_child(top)
	var th := UiKit.hbox(4)
	top.add_child(th)
	th.add_child(UiKit.icon_button("x", _leave, "Leave"))
	var tv := UiKit.vbox(0)
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	th.add_child(tv)
	tv.add_child(UiKit.label(UiKit.mode_name(cfg.mode) + ("" if cfg.mode != "standard" else " chess"), UiKit.TITLE, UiKit.INK, "bold"))
	var tc_text: String = TimeControls.ALL[cfg.time_control].label
	tv.add_child(UiKit.label(tc_text + (", online" if online else "") + ("" if cfg.rated else ", unrated"), UiKit.SMALL, UiKit.MUTED))
	th.add_child(UiKit.spacer())
	th.add_child(UiKit.icon_button("handshake", _offer_draw, "Offer a draw"))
	th.add_child(UiKit.icon_button("flag", _resign, "Resign"))

	# move list as one scrolling line
	_moves_scroll = UiKit.scrollable(ScrollContainer.new())
	_moves_scroll.custom_minimum_size = Vector2(0, 30)
	_moves_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_moves_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	# keep the newest move in view as soon as the strip grows (same frame, no jump)
	var bar := _moves_scroll.get_h_scroll_bar()
	bar.changed.connect(func(): _moves_scroll.scroll_horizontal = int(bar.max_value))
	var mm := UiKit.margin(16, 4, 16, 4)
	_moves_scroll.add_child(mm)
	_moves_box = UiKit.hbox(10)
	mm.add_child(_moves_box)
	# spare height goes above the move list, so the moves, both players and the
	# board stay together as one block
	var top_space := UiKit.spacer(false)
	top_space.size_flags_stretch_ratio = 0.4
	root.add_child(top_space)
	root.add_child(_moves_scroll)

	root.add_child(_player_strip(1))   # top = opponent; _refresh puts the viewer at the bottom

	board_view = BoardView.new()
	board_view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	board_view.set_match(gm)
	var eq: Dictionary = Services.backend.profile().user_cosmetics.equipped
	board_view.set_cosmetics(eq.board, eq.pieces)
	board_view.move_requested.connect(_on_move_requested)
	board_view.square_picked.connect(_on_square_picked)
	board_view.promotion_requested.connect(_on_promotion_requested)
	root.add_child(board_view)

	root.add_child(_player_strip(0))

	var sm := UiKit.margin(16, 6, 16, 2)
	root.add_child(sm)
	# one line, always: a status that wraps would push the board around
	_status = UiKit.label("", UiKit.BODY, UiKit.INK, "medium")
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.custom_minimum_size.x = 1
	sm.add_child(_status)

	var mode_m := UiKit.margin(12, 4, 12, 8)
	mode_m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(mode_m)
	_mode_box = UiKit.vbox(8)
	mode_m.add_child(_mode_box)
	_build_mode_panel()
	root.add_child(UiKit.gap(ins.y))

	_build_curtain()
	_layout_board()


## The board takes the full width when the screen is tall enough, otherwise
## it shrinks so the clocks and the mode panel stay visible.
func _layout_board() -> void:
	if board_view == null:
		return
	var vp := get_viewport_rect().size
	var ins := UiKit.safe_insets()
	var reserved: float = 52 + 30 + 2 * 54 + 36 + MODE_MIN_HEIGHT.get(cfg.mode, 24.0) + 12 + ins.x + ins.y
	var side := floorf(clampf(minf(vp.x, vp.y - reserved), 160.0, 720.0))
	board_view.custom_minimum_size = Vector2(side, side)


func _player_strip(slot: int) -> Control:
	var m := UiKit.margin(12, 6, 12, 6)
	m.custom_minimum_size = Vector2(0, 54)
	var h := UiKit.hbox(10)
	m.add_child(h)
	var disc := PanelContainer.new()
	disc.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 99, UiKit.LINE, 1, 3, 3))
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(disc)
	var info := UiKit.vbox(0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(info)
	var name := UiKit.label("", UiKit.BODY, UiKit.INK, "bold")
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.custom_minimum_size.x = 1
	var sub := UiKit.label("", UiKit.SMALL, UiKit.MUTED)
	info.add_child(name)
	var sub_row := UiKit.hbox(8)
	sub_row.add_child(sub)
	var caps := CapturedView.new()   # draws within the space left, never widens the strip
	caps.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sub_row.add_child(caps)
	info.add_child(sub_row)
	var clock_box := PanelContainer.new()
	clock_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	clock_box.custom_minimum_size = Vector2(92, 40)
	h.add_child(clock_box)
	var clock := UiKit.label("0:00", 22, UiKit.INK, "num")
	clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	clock.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	clock_box.add_child(clock)
	_strips[slot] = {"panel": m, "disc": disc, "name": name, "sub": sub, "caps": caps, "clock_box": clock_box, "clock": clock}
	return m


func _build_mode_panel() -> void:
	if cfg.mode == "dice":
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 14, UiKit.LINE, 1, 14, 10))
		var h := UiKit.hbox(14)
		p.add_child(h)
		_dice = DiceView.new()
		h.add_child(_dice)
		var v := UiKit.vbox(0)
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		_dice_text = UiKit.label("", UiKit.TITLE, UiKit.INK, "bold", true)
		_dice_sub = UiKit.label("", UiKit.SMALL, UiKit.MUTED, "text", true)
		v.add_child(_dice_text)
		v.add_child(_dice_sub)
		_mode_box.add_child(p)
	elif cfg.mode == "uno":
		# effects sit on one fixed-height line that scrolls sideways, so a new
		# effect never changes the height of the panel (and never moves the board)
		var es := UiKit.scrollable(ScrollContainer.new())
		es.custom_minimum_size = Vector2(0, PILL_ROW_HEIGHT)
		es.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		es.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		_effects = UiKit.hbox(6)
		es.add_child(_effects)
		_mode_box.add_child(es)
		var sc := UiKit.scrollable(ScrollContainer.new())
		sc.custom_minimum_size = Vector2(0, 100)
		sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		_hand = UiKit.hbox(6)
		var hm := UiKit.margin(0, 6, 0, 0)
		hm.add_child(_hand)
		sc.add_child(hm)
		_mode_box.add_child(sc)


func _build_curtain() -> void:
	_curtain = ColorRect.new()
	(_curtain as ColorRect).color = UiKit.PAPER
	_curtain.set_anchors_preset(Control.PRESET_FULL_RECT)
	_curtain.visible = false
	_curtain.z_index = 30
	add_child(_curtain)
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	_curtain.add_child(c)
	var v := UiKit.vbox(16)
	v.custom_minimum_size = Vector2(280, 0)
	c.add_child(v)
	var av := UiKit.avatar(72)
	av.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(av)
	_curtain_label = UiKit.label("", UiKit.H2, UiKit.INK, "bold", true)
	_curtain_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_curtain_label)
	var hint := UiKit.label("Their cards stay hidden until they tap Ready.", UiKit.BODY, UiKit.MUTED, "text", true)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(hint)
	v.add_child(UiKit.button("I'm ready", func(): _curtain.visible = false; _refresh(), "primary"))


# ---------------------------------------------------------------- events

func _on_event(ev: Dictionary) -> void:
	match ev.type:
		"moved", "mirror_moved":
			board_view.note_move(ev.uci, ev.piece)
			if gm.side_to_move_in_check():
				Services.sfx.play("check", 30)
			else:
				Services.sfx.play("capture" if int(ev.get("capture", 0)) != 0 else "move", 12)
			if ev.type == "mirror_moved":
				_toast("Mirror copied the move: " + ev.san, UiKit.GEM)
		"mirror_fizzled":
			_toast("Mirror had nothing to copy", UiKit.MUTED)
		"card_played":
			Services.sfx.play("card")
			_toast("%s played %s" % [_seat_name(ev.seat), Cards.NAMES[ev.card]], CardButton.FACE.get(ev.card, UiKit.INK))
		"card_blocked":
			_toast("%s's Shield blocked %s" % [_seat_name(ev.seat), Cards.NAMES[ev.card]], UiKit.FELT)
		"turn_skipped":
			_toast("%s's turn is skipped" % _seat_name(ev.seat), UiKit.DANGER)
		"dice_rolled":
			Services.sfx.play("dice")
			_dice_anim = 0.5
			if _dice:
				_dice.rolling = true
		"draw_offered":
			_on_draw_offered(ev.seat)
		"draw_declined":
			_toast("Draw declined", UiKit.MUTED)
		"rejected":
			var err := str(ev.get("error", ""))
			_toast(CARD_ERRORS.get(err, SERVER_ERRORS.get(err, "That isn't allowed right now")), UiKit.DANGER)
		"turn_started":
			if local_2p and cfg.mode == "uno" and not gm.over:
				_curtain_label.text = "Pass the phone to %s" % _seat_name(ev.seat)
				_curtain.visible = true
		"game_over":
			_show_results.call_deferred()
	_queue_refresh()


func _queue_refresh() -> void:
	if not _refresh_queued:
		_refresh_queued = true
		_refresh.call_deferred()


func _seat_name(seat: int) -> String:
	return str(cfg.players[seat].name)


## A short message in the status line (the board stays unobstructed).
func _toast(text: String, color := UiKit.INK) -> void:
	_flash = {"text": text, "color": color, "until": Time.get_ticks_msec() + 2800}
	_queue_refresh()


# ---------------------------------------------------------------- refresh

func _refresh() -> void:
	_refresh_queued = false
	if gm == null:
		return
	var viewer := viewer_seat()
	board_view.flipped = (viewer == 1)   # by seat, so Reverse does not spin the board
	var hidden := -1
	if gm.mode is UnoMode and gm.mode.fog_on[viewer] and not gm.over:
		hidden = gm.color_for_seat(1 - viewer)
	board_view.hidden_color = hidden
	var my_turn := not gm.over and gm.current_seat() in human_seats and (local_2p or gm.current_seat() == viewer)
	var can_move := my_turn and gm.awaiting() == "move" and _pending_card < 0 and not (_curtain and _curtain.visible)
	board_view.set_legal(gm.legal_moves() if can_move else ([] as Array[int]), can_move)
	_refresh_strips(viewer)
	_refresh_status(viewer, my_turn)
	_refresh_mode_panel()
	_refresh_moves()
	board_view.queue_redraw()


func _refresh_strips(viewer: int) -> void:
	# slot 0 (bottom) = viewer, slot 1 (top) = opponent
	for slot in 2:
		var seat := viewer if slot == 0 else 1 - viewer
		var s: Dictionary = _strips[slot]
		var pl: Dictionary = cfg.players[seat]
		var white := gm.color_for_seat(seat) == Piece.WHITE
		s.name.text = str(pl.name)
		var parts: Array[String] = []
		if pl.kind == "ai":
			parts.append("Rating %d" % Elo.AI_RATING.get(int(pl.difficulty), 1200))
		elif pl.kind == "remote" and (_opp_left or not _opp_online):
			parts.append("Left" if _opp_left else "Reconnecting")
		elif cfg.rated:
			var r := int(Services.backend.profile().user.elo.get(cfg.mode, 1000))
			parts.append("%s %d" % [Elo.tier(r), r])
		if gm.mode is UnoMode:
			var n: int = gm.mode.hands[seat].size()
			parts.append("%d card%s" % [n, "" if n == 1 else "s"])
		s.sub.text = ", ".join(parts)
		var disc: PanelContainer = s.disc
		var king_key := "white" if white else "black"
		if disc.get_meta("king", "") != king_key:
			disc.set_meta("king", king_key)
			UiKit.clear(disc)
			disc.add_child(UiKit.piece_icon(Piece.make(Piece.KING, Piece.WHITE if white else Piece.BLACK), 26))
		_refresh_captures(s.caps, seat)
		s.seat = seat
	_update_clocks()


## The pieces this seat has taken, plus its material lead.
func _refresh_captures(view: CapturedView, seat: int) -> void:
	var taken: Dictionary = gm.stats.seats[seat].captured_types
	var lead := CapturedView.material(taken) - CapturedView.material(gm.stats.seats[1 - seat].captured_types)
	var their_color := Piece.BLACK if seat == 0 else Piece.WHITE   # seats keep their starting colour's pieces
	view.show_captures(taken, their_color, lead)


func _update_clocks() -> void:
	for slot in _strips:
		var s: Dictionary = _strips[slot]
		if not s.has("seat"):
			continue
		var active_turn: bool = not gm.over and gm.current_seat() == s.seat
		if s.get("turn_ring", null) != active_turn:
			# the king disc gets a green ring on the side to move (the only turn cue with no clock)
			s.turn_ring = active_turn
			s.disc.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 99, UiKit.FELT if active_turn else UiKit.LINE, 2 if active_turn else 1, 3, 3))
		if not gm.timed:
			s.clock_box.visible = false
			continue
		var ms: int = gm.clock_ms[s.seat]
		var secs := ceili(ms / 1000.0)
		var txt := "%d:%02d" % [secs / 60, secs % 60]
		if ms < 10000:
			txt = "%d.%d" % [ms / 1000, (ms % 1000) / 100]
		s.clock.text = txt
		var active: bool = not gm.over and gm.current_seat() == s.seat
		var low := ms < 20000
		var bg := UiKit.SURFACE
		var fg := UiKit.INK
		if active:
			bg = UiKit.DANGER if low else UiKit.FELT
			fg = UiKit.SURFACE
		elif low:
			fg = UiKit.DANGER
		var key := "%s|%s" % [bg.to_html(), fg.to_html()]
		if s.get("style", "") != key:
			s.style = key
			s.clock_box.add_theme_stylebox_override("panel", UiKit.box(bg, 10, Color(0, 0, 0, 0) if active else UiKit.LINE, 0 if active else 1, 12, 4))
			s.clock.add_theme_color_override("font_color", fg)


func _refresh_status(viewer: int, my_turn: bool) -> void:
	var color := UiKit.MUTED
	var t := ""
	if gm.over:
		t = "Game over"
	elif not _flash.is_empty():
		t = _flash.text
		color = _flash.color
	else:
		var seat := gm.current_seat()
		if gm.awaiting() == "discard":
			t = "Your hand is full. Tap a card to discard." if my_turn else "%s is discarding" % _seat_name(seat)
		elif _pending_card >= 0:
			t = "Wild Promote: tap one of your pawns"
		elif my_turn:
			t = ("%s, your move" % _seat_name(seat)) if local_2p else "Your move"
			if gm.side_to_move_in_check():
				t += ". You're in check"
		else:
			t = "%s is thinking" % _seat_name(seat)
		if gm.mode is UnoMode and gm.mode.moves_left > 1 and gm.awaiting() == "move":
			t += " (%d moves left)" % gm.mode.moves_left
		color = UiKit.FELT if my_turn else UiKit.MUTED
	_status.text = t
	_status.add_theme_color_override("font_color", color)


func _refresh_mode_panel() -> void:
	if cfg.mode == "dice" and _dice:
		var d: DiceMode = gm.mode
		if _dice_anim <= 0.0:
			_dice.die1 = d.die1
			_dice.die2 = d.die2
			_dice.queue_redraw()
		if d.die1 == 0:
			_dice_text.text = "Waiting for the first roll"
			_dice_sub.text = ""
		elif d.in_check:
			_dice_text.text = "Get out of check"
			_dice_sub.text = "Any piece may move; the dice don't count."
		elif d.free:
			_dice_text.text = "Free roll"
			_dice_sub.text = "Move any piece once."
		else:
			var n := int(d.moves_left)
			_dice_text.text = "%s, %d move%s" % [Piece.NAMES[d.piece_type], n, "" if n == 1 else "s"]
			_dice_sub.text = "Piece die re-rolled once." if d.rerolled else "%s rolled." % _seat_name(gm.current_seat())
	elif cfg.mode == "uno" and _hand:
		_refresh_hand()


func _refresh_hand() -> void:
	var u: UnoMode = gm.mode
	var viewer := viewer_seat()
	var my_turn := not gm.over and gm.current_seat() == viewer and viewer in human_seats
	var discarding := my_turn and gm.awaiting() == "discard"
	var can_play := my_turn and gm.awaiting() == "move" and not u.card_played and gm.turn_moves == 0 and _pending_card < 0
	var hide := _curtain and _curtain.visible
	var hand: Array = u.hands[viewer]
	var key := "%s|%s" % [str(hand), hide]
	if _hand.get_meta("key", "") != key:
		_hand.set_meta("key", key)
		UiKit.clear(_hand)
		for i in hand.size():
			var b := CardButton.new(hand[i], hide)
			b.pressed.connect(_on_card.bind(i))
			_hand.add_child(b)
	for b in _hand.get_children():
		(b as Button).disabled = hide or not (can_play or discarding)
	UiKit.clear(_effects)
	var opp := 1 - viewer
	if discarding:
		_effects.add_child(_pill("Choose a card to discard", "layers", UiKit.DANGER))
	if u.shield[viewer]:
		_effects.add_child(_pill("Your shield is up", "shield", UiKit.FELT))
	if u.shield[opp]:
		_effects.add_child(_pill("Their shield is up", "shield"))
	if u.freeze[viewer].turns > 0:
		_effects.add_child(_pill("Your %ss frozen (%d)" % [Piece.NAMES[u.freeze[viewer].type].to_lower(), u.freeze[viewer].turns], "snowflake", UiKit.DANGER))
	if u.freeze[opp].turns > 0:
		_effects.add_child(_pill("Their %ss frozen" % Piece.NAMES[u.freeze[opp].type].to_lower(), "snowflake", UiKit.FELT))
	if u.reverse_turns > 0:
		_effects.add_child(_pill("Sides swapped (%d)" % u.reverse_turns, "arrow-left-right"))
	if u.mirror_by >= 0:
		_effects.add_child(_pill("Mirror ready", "copy"))
	if u.storm:
		_effects.add_child(_pill("Pawn Storm", "arrow-up-from-line", UiKit.FELT))
	if board_view.hidden_color >= 0:
		_effects.add_child(_pill("Fog of War: their pieces are hidden", "cloud-fog", UiKit.DANGER))
	if u.extra_moves[viewer] > 0:
		_effects.add_child(_pill("%d moves next turn" % u.extra_moves[viewer], "plus"))
	_effects.add_child(_pill("Deck %d" % u.deck.size(), "layers"))
	if _pending_card >= 0:
		var cancel := UiKit.button("Cancel card", _cancel_card_pick, "ghost")
		cancel.custom_minimum_size.y = PILL_ROW_HEIGHT
		_effects.add_child(cancel)


func _pill(text: String, icon_name: String, color := UiKit.MUTED) -> Control:
	var p := PanelContainer.new()
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 99, UiKit.LINE, 1, 10, 4))
	var h := UiKit.hbox(5)
	p.add_child(h)
	h.add_child(UiKit.icon(icon_name, 14, color))
	h.add_child(UiKit.label(text, UiKit.CAPTION, color if color != UiKit.MUTED else UiKit.INK, "medium"))
	return p


func _refresh_moves() -> void:
	var log: Array = gm.move_log
	if log.size() < _moves_shown:
		UiKit.clear(_moves_box)
		_moves_shown = 0
	if log.size() == _moves_shown:
		return
	for i in range(_moves_shown, log.size()):
		var e: Dictionary = log[i]
		var white: bool = gm.color_for_seat(e.seat) == Piece.WHITE if cfg.mode != "standard" else e.seat == 0
		if cfg.mode == "standard":
			if white:
				_moves_box.add_child(UiKit.label("%d." % (i / 2 + 1), UiKit.SMALL, UiKit.FAINT, "num"))
			_moves_box.add_child(UiKit.label(str(e.san), UiKit.SMALL, UiKit.INK, "medium"))
		else:
			var h := UiKit.hbox(4)
			var dot := Panel.new()
			dot.custom_minimum_size = Vector2(8, 8)
			dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			dot.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE if white else UiKit.INK, 99, UiKit.INK, 1, 0, 0))
			h.add_child(dot)
			h.add_child(UiKit.label(str(e.san), UiKit.SMALL, UiKit.INK, "medium"))
			_moves_box.add_child(h)
	_moves_shown = log.size()


# ---------------------------------------------------------------- input

func _active_human_seat() -> int:
	return gm.current_seat() if gm.current_seat() in human_seats else -1


func _on_move_requested(uci: String) -> void:
	var seat := _active_human_seat()
	if seat < 0:
		return
	var r := gm.submit(seat, {"type": "move", "uci": uci})
	if not r.ok:
		_toast("That move isn't allowed", UiKit.DANGER)
	_refresh()


func _on_promotion_requested(base_uci: String, color: int) -> void:
	_piece_picker("Promote to", color, [Piece.QUEEN, Piece.ROOK, Piece.BISHOP, Piece.KNIGHT], func(t: int):
		_on_move_requested(base_uci + Piece.LETTERS[t]))


## A sheet with one tile per piece type; `cb` receives the chosen type.
func _piece_picker(title: String, color: int, types: Array, cb: Callable, on_cancel := Callable()) -> void:
	var s := UiKit.sheet(self, title, on_cancel)
	var h := UiKit.hbox(8)
	s.body.add_child(h)
	var skin := Cosmetics.colors(Services.backend.profile().user_cosmetics.equipped.pieces, "pieces")
	for t in types:
		var v := UiKit.vbox(2)
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		var pi := UiKit.piece_icon(Piece.make(t, color), 44, skin)
		pi.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(pi)
		var nl := UiKit.label(Piece.NAMES[t], UiKit.CAPTION, UiKit.MUTED, "medium")
		nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(nl)
		var b := UiKit.tile(v, func():
			s.close.call()
			cb.call(t), false, Vector2(0, 84))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(b)


func _on_card(index: int) -> void:
	var seat := _active_human_seat()
	if seat < 0:
		return
	var u: UnoMode = gm.mode
	if gm.awaiting() == "discard":
		gm.submit(seat, {"type": "discard", "index": index})
		return
	var card: int = u.hands[seat][index]
	match card:
		Cards.FREEZE:
			_piece_picker("Freeze which of their pieces?", gm.color_for_seat(1 - seat),
				[Piece.QUEEN, Piece.ROOK, Piece.BISHOP, Piece.KNIGHT, Piece.PAWN], func(t: int):
					_submit_card(seat, {"type": "play_card", "index": index, "piece_type": t}))
		Cards.WILD_PROMOTE:
			var pawns: Array[int] = []
			var pawn := Piece.make(Piece.PAWN, gm.color_for_seat(seat))
			for sq in 64:
				if gm.board.squares[sq] == pawn:
					pawns.append(sq)
			if pawns.is_empty():
				_toast("You have no pawns to promote", UiKit.DANGER)
				return
			_pending_card = index
			board_view.pick_mode = true
			board_view.pick_squares = pawns
			_refresh()
		_:
			_submit_card(seat, {"type": "play_card", "index": index})


const CARD_ERRORS := {
	"in_check": "You can't play Wild Promote while in check",
	"reverse_not_possible": "Reverse would leave no legal move",
	"card_already_played": "You've already played a card this turn",
	"card_after_move": "Play cards before you move",
}


func _submit_card(seat: int, cmd: Dictionary) -> void:
	var r := gm.submit(seat, cmd)
	if not r.ok:
		_toast(CARD_ERRORS.get(r.error, "You can't play that card now"), UiKit.DANGER)
	_refresh()


func _on_square_picked(sq: int) -> void:
	var seat := _active_human_seat()
	if seat < 0 or _pending_card < 0:
		return
	var index := _pending_card
	_piece_picker("Promote this pawn to", gm.color_for_seat(seat), [Piece.QUEEN, Piece.ROOK, Piece.BISHOP, Piece.KNIGHT], func(t: int):
		_cancel_card_pick()
		_submit_card(seat, {"type": "play_card", "index": index, "square": Move.sq_name(sq), "promo": Piece.LETTERS[t]}))


func _cancel_card_pick() -> void:
	_pending_card = -1
	board_view.pick_mode = false
	board_view.pick_squares = []
	_refresh()


func _offer_draw() -> void:
	var seat := human_seats[0] if not local_2p else gm.current_seat()
	if gm.over or seat < 0:
		return
	gm.submit(seat, {"type": "offer_draw"})


func _on_draw_offered(seat: int) -> void:
	var other := 1 - seat
	if online:
		if seat == human_seats[0]:
			_toast("Draw offered", UiKit.MUTED)
		else:
			UiKit.confirm(self, "%s offers a draw" % _seat_name(seat), "Do you accept?",
				"Accept draw", func(): gm.submit(other, {"type": "accept_draw"}), false,
				"Decline", func(): gm.submit(other, {"type": "decline_draw"}))
		return
	if cfg.players[other].kind == "ai":
		# the computer accepts only when it is clearly worse
		var b := gm.board
		var white_view := ChessAI.evaluate(b) * (1 if b.side == Piece.WHITE else -1)
		var ai_view := white_view if gm.color_for_seat(other) == Piece.WHITE else -white_view
		if ai_view < -150:
			gm.submit(other, {"type": "accept_draw"})
		else:
			gm.submit(other, {"type": "decline_draw"})
			_toast("The computer declines the draw", UiKit.MUTED)
	else:
		UiKit.confirm(self, "%s offers a draw" % _seat_name(seat), "%s, do you accept?" % _seat_name(other),
			"Accept draw", func(): gm.submit(other, {"type": "accept_draw"}), false,
			"Decline", func(): gm.submit(other, {"type": "decline_draw"}))


func _resign() -> void:
	if gm.over:
		return
	var seat := gm.current_seat() if local_2p else (human_seats[0] if not human_seats.is_empty() else -1)
	if seat < 0:
		return
	UiKit.confirm(self, "Resign this game?", "It counts as a loss.", "Resign", func(): gm.submit(seat, {"type": "resign"}), true)


func _leave() -> void:
	if online:
		if gm.over:
			_leave_online()
		else:
			UiKit.confirm(self, "Leave the game?", "Leaving counts as resigning.", "Resign and leave", _leave_online, true)
		return
	if gm.over or not cfg.rated or human_seats.is_empty():
		Services.goto("menu")
		return
	UiKit.confirm(self, "Leave the game?", "Leaving a rated game counts as resigning.", "Resign and leave", func():
		gm.submit(human_seats[0], {"type": "resign"})
		Services.goto("menu"), true)


# ---------------------------------------------------------------- results

func _show_results() -> void:
	if _results_open:
		return
	_results_open = true
	_curtain.visible = false
	UiKit.close_top_sheet()
	_refresh()
	var w: int = gm.result.winner_seat
	var title := "Draw"
	var color := UiKit.INK
	var sound := "draw"
	if gm.result.reason == "aborted":
		title = "Game aborted"
	elif local_2p or human_seats.is_empty():
		if w >= 0:
			title = "%s wins" % _seat_name(w)
			sound = "win"
	else:
		var me := human_seats[0]
		if w == me:
			title = "You won"
			color = UiKit.FELT
			sound = "win"
		elif w >= 0:
			title = "You lost"
			color = UiKit.DANGER
			sound = "lose"
	Services.sfx.play(sound, 40)
	var reason: String = REASONS.get(gm.result.reason, str(gm.result.reason))
	var rows: Array = []
	if cfg.rated and not human_seats.is_empty() and not local_2p:
		var result := GameResult.from_match(gm, human_seats[0])
		var s: Dictionary = await Services.backend.report_game_result(result)
		if not is_inside_tree():
			return
		rows.append(UiKit.row(UiKit.icon("coins", 22, UiKit.COIN), "Coins", "", UiKit.amount("coin", int(s.coins), UiKit.TITLE, "+")))
		var p: Dictionary = Services.backend.profile()
		var need := Economy.xp_to_next(int(p.user.level))
		var xp_box := UiKit.vbox(4)
		xp_box.custom_minimum_size = Vector2(120, 0)
		var xl := UiKit.label("+%d XP" % int(s.xp), UiKit.TITLE, UiKit.FELT, "num")
		xl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		xp_box.add_child(xl)
		xp_box.add_child(UiKit.progress(int(p.user.xp), need))
		rows.append(UiKit.row(UiKit.icon("star", 22, UiKit.FELT), "Level %d" % int(p.user.level), "%d of %d XP" % [int(p.user.xp), need], xp_box))
		for lv in s.level_ups:
			rows.append(UiKit.row(UiKit.icon("sparkles", 22, UiKit.FELT), "Reached level %d" % lv, "", UiKit.amount("coin", Economy.levelup_coins(lv), UiKit.BODY, "+")))
		var d: int = int(s.elo_after) - int(s.elo_before)
		var tier := Elo.tier(int(s.elo_after))
		var elo_h := UiKit.hbox(6)
		elo_h.add_child(UiKit.label(str(s.elo_after), UiKit.TITLE, UiKit.INK, "num"))
		elo_h.add_child(UiKit.label("%s%d" % ["+" if d >= 0 else "", d], UiKit.SMALL, UiKit.FELT if d >= 0 else UiKit.DANGER, "num"))
		rows.append(UiKit.row(UiKit.mode_icon(cfg.mode, 22), "%s rating" % UiKit.mode_name(cfg.mode), tier, elo_h))
		for q in s.quests_completed:
			rows.append(UiKit.row(UiKit.icon("scroll-text", 22, UiKit.COIN_INK), "Quest complete", str(q)))
		for a in s.achievements:
			rows.append(UiKit.row(UiKit.icon("trophy", 22, UiKit.GEM), "Trophy unlocked", str(a)))
		for u in s.unlocks:
			rows.append(UiKit.row(UiKit.icon("sparkles", 22, UiKit.FELT), "Unlocked", str(u)))
		if not s.quests_completed.is_empty() or not s.achievements.is_empty():
			Services.sfx.play("reward")

	var sh := UiKit.sheet(self, "")
	var body: VBoxContainer = sh.body
	var head := UiKit.vbox(2)
	body.add_child(head)
	var tl := UiKit.label(title, UiKit.H1, color, "display")
	head.add_child(tl)
	head.add_child(UiKit.label(reason.capitalize() if w < 0 else reason.left(1).to_upper() + reason.substr(1), UiKit.BODY, UiKit.MUTED))
	if rows.is_empty():
		var why := "Friend games are unrated for now, so no rewards or rating change." if online else "Unrated game, so no rewards or rating change."
		body.add_child(UiKit.label(why, UiKit.BODY, UiKit.MUTED, "text", true))
	else:
		body.add_child(UiKit.group(rows))
	var h := UiKit.hbox(10)
	body.add_child(h)
	var home := UiKit.button("Home", _leave_online if online else func(): Services.goto("menu"))
	home.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(home)
	var again := UiKit.button("Rematch", _rematch, "primary", "rotate-ccw")
	again.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(again)
	_rematch_btn = again
	_update_rematch_button()
	body.add_child(UiKit.button("Look at the board", sh.close, "ghost"))


func _rematch() -> void:
	if online:
		Online.rematch()
		_rematch_btn.disabled = true
		_update_rematch_button()
		return
	var c := MatchConfig.from_dict(cfg.to_dict())
	c.seed = randi()
	Services.pending_config = c
	UiKit.close_top_sheet()
	get_tree().reload_current_scene()
