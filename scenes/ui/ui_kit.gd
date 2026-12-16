class_name UiKit
extends RefCounted
## The phone UI's design system: colour and type tokens, the theme, and the
## small components every screen is built from. Sizes are dp: the viewport is
## 360 x 640 and stretches to the device.
##
## Look: light and flat. One accent (felt green) for actions and selection;
## gold and violet appear only next to coin and gem amounts. Type is Nunito, a
## rounded face that reads as a game; numbers use its heavy weight with
## fixed-width digits so clocks don't wobble.

# ---------------------------------------------------------------- tokens

## How far (dp) a finger may move and still count as a tap; beyond it the touch scrolls.
const TAP_SLOP := 10.0

const PAPER := Color("#f2f4f1")      # app background
const SURFACE := Color("#ffffff")    # groups, sheets, bars
const SUNK := Color("#e5e9e4")       # tracks, pressed rows, segmented control
const INK := Color("#18201c")
const MUTED := Color("#68716c")
const FAINT := Color("#a3aaa5")
const LINE := Color("#dce1db")
const FELT := Color("#2c7a57")       # the accent
const FELT_DARK := Color("#205d42")
const FELT_SOFT := Color("#dcede3")
const COIN := Color("#e3a008")
const COIN_INK := Color("#8a6100")
const GEM := Color("#6e4fe0")
const DANGER := Color("#c93b3b")
const DANGER_SOFT := Color("#f7e1e1")

const CAPTION := 12
const SMALL := 13
const BODY := 15
const TITLE := 17
const H2 := 21
const H1 := 30

const TABS := [
	["menu", "house", "Home"], ["quests", "scroll-text", "Quests"], ["achievements", "trophy", "Trophies"],
	["shop", "store", "Shop"], ["profile", "user-round", "Profile"],
]

static var _theme: Theme
static var _fonts := {}
static var _sheets: Array = []


# ---------------------------------------------------------------- fonts

## kinds: text, medium, bold (normal width) and num, display (expanded, tabular figures)
static func font(kind := "text") -> Font:
	if _fonts.has(kind):
		return _fonts[kind]
	var base: FontFile = load("res://assets/fonts/Nunito.ttf")
	if base.fallbacks.is_empty():
		var fb: Array[Font] = [load("res://assets/fonts/DejaVuSans.ttf") as Font]
		base.fallbacks = fb
	var weight: int = {"text": 500, "medium": 650, "bold": 800, "num": 800, "display": 900}.get(kind, 500)
	var ts := TextServerManager.get_primary_interface()
	var fv := FontVariation.new()
	fv.base_font = base
	fv.variation_opentype = {ts.name_to_tag("wght"): weight}
	if kind == "num" or kind == "display":
		fv.opentype_features = {ts.name_to_tag("tnum"): 1}
	_fonts[kind] = fv
	return fv


# ---------------------------------------------------------------- theme

static func box(bg: Color, radius := 12, border := Color(0, 0, 0, 0), bw := 0, pad_h := 16.0, pad_v := 10.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func make_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font("text")
	t.default_font_size = BODY
	t.set_color("font_color", "Label", INK)

	t.set_font("font", "Button", font("medium"))
	t.set_stylebox("normal", "Button", box(SURFACE, 12, LINE, 1))
	t.set_stylebox("hover", "Button", box(Color("#f8f9f7"), 12, LINE, 1))
	t.set_stylebox("pressed", "Button", box(SUNK, 12, LINE, 1))
	t.set_stylebox("hover_pressed", "Button", box(SUNK, 12, LINE, 1))
	t.set_stylebox("disabled", "Button", box(PAPER, 12, LINE, 1))
	t.set_stylebox("focus", "Button", box(Color(0, 0, 0, 0), 12, FELT, 2))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		t.set_color(c, "Button", INK)
	t.set_color("font_disabled_color", "Button", FAINT)
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		t.set_color(c, "Button", INK)
	t.set_color("icon_disabled_color", "Button", FAINT)
	t.set_constant("h_separation", "Button", 8)
	t.set_constant("icon_max_width", "Button", 20)

	t.set_stylebox("normal", "LineEdit", box(SURFACE, 12, LINE, 1, 14, 10))
	t.set_stylebox("focus", "LineEdit", box(Color(0, 0, 0, 0), 12, FELT, 2, 14, 10))
	t.set_stylebox("read_only", "LineEdit", box(PAPER, 12, LINE, 1, 14, 10))
	t.set_color("font_color", "LineEdit", INK)
	t.set_color("font_placeholder_color", "LineEdit", FAINT)
	t.set_color("caret_color", "LineEdit", FELT)
	t.set_color("selection_color", "LineEdit", FELT_SOFT)

	t.set_stylebox("background", "ProgressBar", box(SUNK, 99, Color(0, 0, 0, 0), 0, 0, 0))
	t.set_stylebox("fill", "ProgressBar", box(FELT, 99, Color(0, 0, 0, 0), 0, 0, 0))
	t.set_stylebox("panel", "PanelContainer", box(SURFACE, 14, LINE, 1, 0, 0))
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	for bar in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", bar, StyleBoxEmpty.new())
		t.set_stylebox("scroll_focus", bar, StyleBoxEmpty.new())
		for g in ["grabber", "grabber_highlight", "grabber_pressed"]:
			t.set_stylebox(g, bar, box(Color(INK, 0.16), 99, Color(0, 0, 0, 0), 0, 1.5, 1.5))
	var sep := StyleBoxLine.new()
	sep.color = LINE
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)
	t.set_stylebox("panel", "TooltipPanel", box(INK, 8, Color(0, 0, 0, 0), 0, 10, 6))
	t.set_color("font_color", "TooltipLabel", SURFACE)
	t.set_font_size("font_size", "TooltipLabel", SMALL)
	_theme = t
	return t


# ---------------------------------------------------------------- basics

static func label(text: String, size := BODY, color := INK, kind := "text", wrap := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if kind != "text":
		l.add_theme_font_override("font", font(kind))
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func vbox(sep := 12) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	return v


static func hbox(sep := 12) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	return h


static func margin(l := 16, t := 12, r := 16, b := 12) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", l)
	m.add_theme_constant_override("margin_top", t)
	m.add_theme_constant_override("margin_right", r)
	m.add_theme_constant_override("margin_bottom", b)
	return m


static func spacer(h := true) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if h:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


static func gap(dp: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(dp, dp)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func icon(name: String, size := 24.0, color := INK) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = Art.icon(name, size)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(size, size)
	tr.modulate = color
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return tr


static func piece_icon(p: int, size := 28.0, skin := {}) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = Art.piece_dp(p, size, skin)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(size, size)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return tr


static func progress(value: float, max_value: float, color := FELT, height := 6) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.max_value = maxf(1.0, max_value)
	pb.value = clampf(value, 0.0, pb.max_value)
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(0, height)
	pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if color != FELT:
		pb.add_theme_stylebox_override("fill", box(color, 99, Color(0, 0, 0, 0), 0, 0, 0))
	return pb


static func hairline(inset := 16) -> Control:
	var m := margin(inset, 0, 0, 0)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := ColorRect.new()
	line.color = LINE
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(line)
	return m


# ---------------------------------------------------------------- buttons

## styles: primary (felt), secondary (outlined), ghost (text only), danger, light (white on felt)
static func button(text: String, cb: Callable, style := "secondary", icon_name := "") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)
	b.focus_mode = Control.FOCUS_NONE
	if icon_name != "":
		b.icon = Art.icon(icon_name, 20)
	if cb.is_valid():
		b.pressed.connect(cb)
	style_button(b, style)
	return b


static func style_button(b: Button, style: String) -> void:
	var fg := INK
	match style:
		"primary":
			_button_boxes(b, box(FELT, 12), box(FELT_DARK, 12), box(SUNK, 12))
			fg = SURFACE
			b.add_theme_font_override("font", font("bold"))
		"light":
			_button_boxes(b, box(SURFACE, 12), box(FELT_SOFT, 12), box(SUNK, 12))
			fg = FELT_DARK
			b.add_theme_font_override("font", font("bold"))
		"ghost":
			var empty := StyleBoxEmpty.new()
			empty.content_margin_left = 12
			empty.content_margin_right = 12
			_button_boxes(b, empty, box(SUNK, 12, Color(0, 0, 0, 0), 0, 12), empty)
			fg = FELT
		"danger":
			_button_boxes(b, box(SURFACE, 12, LINE, 1), box(DANGER_SOFT, 12, LINE, 1), box(PAPER, 12, LINE, 1))
			fg = DANGER
		_:
			return
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color",
			"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(c, fg)


static func _button_boxes(b: Button, normal: StyleBox, pressed: StyleBox, disabled: StyleBox) -> void:
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", normal)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


## A 44 dp square button holding one icon.
static func icon_button(name: String, cb: Callable, tip := "", color := INK) -> Button:
	var b := Button.new()
	b.icon = Art.icon(name, 22)
	b.tooltip_text = tip
	b.custom_minimum_size = Vector2(44, 44)
	b.focus_mode = Control.FOCUS_NONE
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_constant_override("icon_max_width", 22)
	var empty := StyleBoxEmpty.new()
	_button_boxes(b, empty, box(SUNK, 22, Color(0, 0, 0, 0), 0, 0, 0), empty)
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(c, color)
	b.add_theme_color_override("icon_disabled_color", FAINT)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


## A button whose face is built from child controls (they ignore the mouse).
static func tile(content: Control, cb: Callable, selected := false, min_size := Vector2(0, 56), radius := 12) -> Button:
	var b := Button.new()
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_NONE
	b.clip_contents = true
	mark_tile(b, selected, radius)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ignore_mouse(content)
	b.add_child(content)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func mark_tile(b: Button, selected: bool, radius := 12) -> void:
	if selected:
		_button_boxes(b, box(FELT_SOFT, radius, FELT, 2, 0, 0), box(FELT_SOFT, radius, FELT_DARK, 2, 0, 0), box(PAPER, radius, LINE, 1, 0, 0))
	else:
		_button_boxes(b, box(SURFACE, radius, LINE, 1, 0, 0), box(SUNK, radius, LINE, 1, 0, 0), box(PAPER, radius, LINE, 1, 0, 0))


static func _ignore_mouse(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for ch in c.get_children():
		if ch is Control:
			_ignore_mouse(ch)


## Segmented control. options: [[id, label, enabled(bool, optional), icon(optional)]]
static func segmented(options: Array, selected: String, cb: Callable) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(SUNK, 12, Color(0, 0, 0, 0), 0, 3, 3))
	var h := hbox(3)
	p.add_child(h)
	for o in options:
		var id: String = o[0]
		var enabled: bool = o[2] if o.size() > 2 else true
		var b := Button.new()
		b.text = o[1]
		b.custom_minimum_size = Vector2(0, 40)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.disabled = not enabled
		if o.size() > 3 and str(o[3]) != "":
			b.icon = Art.icon(o[3], 18)
			b.add_theme_constant_override("icon_max_width", 16)
		var empty := StyleBoxEmpty.new()
		if id == selected:
			_button_boxes(b, box(SURFACE, 10, LINE, 1, 8, 6), box(SURFACE, 10, LINE, 1, 8, 6), empty)
			b.add_theme_font_override("font", font("bold"))
		else:
			_button_boxes(b, empty, box(Color(SURFACE, 0.5), 10, Color(0, 0, 0, 0), 0, 8, 6), empty)
		var fg := INK if id == selected else MUTED
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
				"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
			b.add_theme_color_override(c, fg)
		b.pressed.connect(func(): cb.call(id))
		h.add_child(b)
	return p


# ---------------------------------------------------------------- lists

## A white group of rows separated by hairlines.
static func group(rows: Array) -> PanelContainer:
	var p := PanelContainer.new()
	var v := vbox(0)
	p.add_child(v)
	for i in rows.size():
		if i > 0:
			v.add_child(hairline())
		v.add_child(rows[i])
	return p


## One list row: optional leading control, title + optional subtitle, optional trailing control.
## A row with a callback is tappable (it ignores drags, so lists still scroll).
static func row(lead: Control, title: String, sub := "", trail: Control = null, cb := Callable(), title_kind := "medium") -> MarginContainer:
	var m := margin(16, 12, 14, 12)
	m.custom_minimum_size = Vector2(0, 56)
	var h := hbox(12)
	m.add_child(h)
	if lead:
		lead.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(lead)
	var tv := vbox(2)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(tv)
	if title != "":
		tv.add_child(label(title, BODY, INK, title_kind, true))
	if sub != "":
		tv.add_child(label(sub, SMALL, MUTED, "text", true))
	if trail:
		trail.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(trail)
	m.set_meta("text_box", tv)
	if cb.is_valid():
		make_tappable(m, cb)
	return m


## Calls `cb` on a tap. A finger that moves more than a few pixels is a scroll, not a tap.
## Positions are compared in viewport space: in local space a row that scrolls along
## with the finger would look as if the finger never moved.
static func make_tappable(c: Control, cb: Callable) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
			if ev.pressed:
				c.set_meta("press_at", ev.global_position)
			elif c.has_meta("press_at"):
				var moved: float = (ev.global_position - c.get_meta("press_at")).length()
				c.remove_meta("press_at")
				if moved < TAP_SLOP:
					cb.call()
		elif ev is InputEventMouseMotion and c.has_meta("press_at"):
			if (ev.global_position - c.get_meta("press_at")).length() >= TAP_SLOP:
				c.remove_meta("press_at"))


## Lets a finger drag scroll `sc` wherever it lands, on rows, panels, tiles or buttons:
## every control inside that would stop the touch passes it on instead (now and when
## added later). Buttons still get taps; Godot cancels their press once a scroll starts.
static func scrollable(sc: ScrollContainer) -> ScrollContainer:
	sc.scroll_deadzone = int(TAP_SLOP)
	var on_added := func(n: Node):
		if n is Control and sc.is_ancestor_of(n):
			_pass_drags(n)
	sc.tree_entered.connect(func():
		_pass_drags(sc)
		if not sc.get_tree().node_added.is_connected(on_added):
			sc.get_tree().node_added.connect(on_added))
	sc.tree_exiting.connect(func():
		if sc.get_tree().node_added.is_connected(on_added):
			sc.get_tree().node_added.disconnect(on_added))
	return sc


## Removes and frees every child now. queue_free alone leaves the old children in
## their container until the frame ends, so for one frame old and new are laid out
## together and everything around them jumps.
static func clear(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


static func _pass_drags(n: Node) -> void:
	if n is Control and not (n is ScrollContainer) and (n as Control).mouse_filter == Control.MOUSE_FILTER_STOP:
		(n as Control).mouse_filter = Control.MOUSE_FILTER_PASS
	for c in n.get_children():
		_pass_drags(c)


static func section(title: String, trailing := "") -> Control:
	var m := margin(4, 10, 4, 0)
	var h := hbox(8)
	m.add_child(h)
	h.add_child(label(title, TITLE, INK, "bold"))
	h.add_child(spacer())
	if trailing != "":
		var tl := label(trailing, SMALL, MUTED)
		tl.size_flags_vertical = Control.SIZE_SHRINK_END
		h.add_child(tl)
	return m


static func chevron() -> TextureRect:
	return icon("chevron-right", 18, FAINT)


# ---------------------------------------------------------------- money & badges

static func format_int(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## Coin or gem mark followed by an amount. prefix: "" or "+".
static func amount(kind: String, value: int, size := BODY, prefix := "", color := Color(0, 0, 0, 0)) -> HBoxContainer:
	var h := hbox(5)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := CurrencyMark.new()
	mark.kind = kind
	mark.custom_minimum_size = Vector2(size, size) * 0.95
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(mark)
	var col := color if color.a > 0 else (COIN_INK if kind == "coin" else GEM)
	h.add_child(label(prefix + format_int(value), size, col, "num"))
	return h


static func tier_color(tier: String) -> Color:
	return Elo.TIER_COLORS.get(tier, AchievementDefs.TIER_COLORS.get(tier, MUTED))


static func mode_name(mode: String) -> String:
	match mode:
		"uno": return "Uno Chess"
		"dice": return "Dice Chess"
	return "Standard"


static func mode_icon(mode: String, size := 24.0, color := INK) -> Control:
	match mode:
		"dice": return icon("dice-5", size, color)
		"uno": return icon("layers", size, color)
	var p := piece_icon(Piece.make(Piece.KNIGHT, Piece.BLACK), size * 1.1)
	p.modulate = color
	return p


static func avatar(size: float, frame := Color(0, 0, 0, 0), level := 0) -> Avatar:
	var a := Avatar.new()
	a.frame_color = frame
	a.level = level
	a.custom_minimum_size = Vector2(size, size)
	a.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return a


# ---------------------------------------------------------------- screen frame

## Safe-area insets (top, bottom) in dp; zero on desktop.
static func safe_insets() -> Vector2:
	if not OS.has_feature("mobile"):
		return Vector2.ZERO
	var tree := Engine.get_main_loop() as SceneTree
	var safe := DisplayServer.get_display_safe_area()
	var win := DisplayServer.window_get_size()
	if win.y <= 0 or tree == null:
		return Vector2.ZERO
	var k: float = tree.root.get_visible_rect().size.y / float(win.y)
	return Vector2(maxf(0.0, safe.position.y * k), maxf(0.0, (win.y - safe.end.y) * k))


## Builds the standard frame on `host` and returns the content box.
## opts: back (Callable), tab (String: shows the bottom bar), wallet (bool),
##       scroll (bool, default true), header (Control replacing the top bar)
static func screen(host: Control, title: String, opts := {}) -> VBoxContainer:
	host.theme = make_theme()
	var bg := ColorRect.new()
	bg.color = PAPER
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.add_child(bg)
	var root := vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.add_child(root)
	var ins := safe_insets()
	root.add_child(gap(ins.x))
	if opts.has("header"):
		root.add_child(opts.header)
	else:
		root.add_child(top_bar(title, opts.get("back", Callable()), opts.get("wallet", false)))
	var content := vbox(12)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if opts.get("scroll", true):
		var sc := scrollable(ScrollContainer.new())
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var m := margin(16, 4, 16, 24)
		m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(m)
		m.add_child(content)
		root.add_child(sc)
		host.set_meta("scroll", sc)
	else:
		var m := margin(16, 4, 16, 16)
		m.size_flags_vertical = Control.SIZE_EXPAND_FILL
		m.add_child(content)
		root.add_child(m)
	if opts.has("tab"):
		root.add_child(bottom_nav(opts.tab))
	var bottom := ColorRect.new()
	bottom.color = SURFACE if opts.has("tab") else PAPER
	bottom.custom_minimum_size = Vector2(0, ins.y)
	root.add_child(bottom)
	host.set_meta("root", root)
	return content


static func top_bar(title: String, back := Callable(), wallet := false) -> Control:
	var m := margin(8 if back.is_valid() else 20, 6, 16, 6)
	m.custom_minimum_size = Vector2(0, 56)
	var h := hbox(6)
	m.add_child(h)
	if back.is_valid():
		h.add_child(icon_button("chevron-left", back, "Back"))
	var t := label(title, H2, INK, "bold")
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(t)
	h.add_child(spacer())
	if wallet:
		h.add_child(wallet_view())
	return m


static func wallet_view() -> Control:
	var p: Dictionary = Services.backend.profile()
	var h := hbox(14)
	h.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(amount("coin", int(p.user.coins), BODY, "", INK))
	h.add_child(amount("gem", int(p.user.gems), BODY, "", INK))
	return h


static func bottom_nav(active: String) -> Control:
	var p := PanelContainer.new()
	var sb := box(SURFACE, 0, LINE, 0, 4, 4)
	sb.border_width_top = 1
	p.add_theme_stylebox_override("panel", sb)
	var h := hbox(0)
	p.add_child(h)
	for tab in TABS:
		var key: String = tab[0]
		var b := Button.new()
		b.text = tab[2]
		b.icon = Art.icon(tab[1], 24)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 58)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_constant_override("icon_max_width", 24)
		b.add_theme_constant_override("h_separation", 2)
		b.add_theme_font_size_override("font_size", CAPTION)
		var empty := StyleBoxEmpty.new()
		_button_boxes(b, empty, empty, empty)
		var fg := FELT if key == active else MUTED
		if key == active:
			b.add_theme_font_override("font", font("bold"))
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
				"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
			b.add_theme_color_override(c, fg)
		if key != active:
			b.pressed.connect(func(): Services.goto(key))
		h.add_child(b)
	return p


# ---------------------------------------------------------------- overlays

## Snackbar near the bottom of the screen. tone: info, good, bad
static func toast(host: Control, text: String, tone := "info") -> void:
	if not is_instance_valid(host) or not host.is_inside_tree():
		return
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(INK, 12, Color(0, 0, 0, 0), 0, 16, 12))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h := hbox(10)
	p.add_child(h)
	var ic: Array = {"good": ["check", Color("#7fd3a6")], "bad": ["x", Color("#f19a9a")]}.get(tone, [])
	if not ic.is_empty():
		h.add_child(icon(ic[0], 18, ic[1]))
	h.add_child(label(text, BODY, SURFACE, "medium", true))
	_ignore_mouse(p)    # a toast never blocks taps or scrolling under it
	var stack: int = host.get_meta("toasts", 0)
	host.set_meta("toasts", stack + 1)
	host.add_child(p)
	p.z_index = 60
	p.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	p.offset_left = 16
	p.offset_right = -16
	var bottom := -(92.0 + safe_insets().y + stack * 60.0)
	p.offset_bottom = bottom
	p.offset_top = bottom - 48
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	p.modulate.a = 0.0
	var tw := p.create_tween()
	tw.tween_property(p, "modulate:a", 1.0, 0.18)
	tw.tween_interval(2.6)
	tw.tween_property(p, "modulate:a", 0.0, 0.3)
	tw.tween_callback(func():
		if is_instance_valid(host):
			host.set_meta("toasts", maxi(0, int(host.get_meta("toasts", 1)) - 1))
		p.queue_free())


## Bottom sheet. Returns {root, body, close}. Tapping the dim area runs on_dismiss
## (or just closes); Android back closes the top sheet the same way.
static func sheet(host: Control, title := "", on_dismiss := Callable()) -> Dictionary:
	var overlay := Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 40
	overlay.theme = make_theme()
	var dim := ColorRect.new()
	dim.color = Color(INK, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(dim)
	var p := PanelContainer.new()
	var sb := box(SURFACE, 0, Color(0, 0, 0, 0), 0, 20, 0)
	sb.corner_radius_top_left = 24
	sb.corner_radius_top_right = 24
	sb.content_margin_top = 22
	sb.content_margin_bottom = 20 + safe_insets().y
	p.add_theme_stylebox_override("panel", sb)
	p.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	overlay.add_child(p)
	var v := vbox(14)
	p.add_child(v)
	if title != "":
		v.add_child(label(title, H2, INK, "bold", true))
	# the body scrolls once the sheet would reach the top of the screen
	var sc := scrollable(ScrollContainer.new())
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	var body := vbox(14)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(body)
	var fit := func():
		if not is_instance_valid(sc) or not sc.is_inside_tree():
			return
		var chrome := p.get_combined_minimum_size().y - sc.custom_minimum_size.y
		var room := overlay.get_viewport_rect().size.y - safe_insets().x - 48.0 - chrome
		sc.custom_minimum_size.y = minf(body.get_combined_minimum_size().y, maxf(room, 120.0))
	body.minimum_size_changed.connect(fit)
	host.add_child(overlay)
	fit.call()
	var closed := [false]
	var close := func():
		if closed[0]:
			return
		closed[0] = true
		_sheets.erase(overlay)
		if is_instance_valid(overlay):
			overlay.queue_free()
	var dismiss := func():
		close.call()
		if on_dismiss.is_valid():
			on_dismiss.call()
	overlay.set_meta("dismiss", dismiss)
	dim.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			dismiss.call())
	_sheets.append(overlay)
	overlay.modulate.a = 0.0
	overlay.create_tween().tween_property(overlay, "modulate:a", 1.0, 0.14)
	return {"root": overlay, "body": body, "close": close}


## Closes the topmost sheet (Android back). Returns false if none was open.
static func close_top_sheet() -> bool:
	while not _sheets.is_empty():
		var s: Variant = _sheets.pop_back()
		if is_instance_valid(s) and (s as Node).is_inside_tree() and not (s as Node).is_queued_for_deletion():
			_sheets.append(s)
			(s as Node).get_meta("dismiss").call()
			return true
	return false


static func confirm(host: Control, title: String, text: String, ok_text: String, on_ok: Callable, danger := false, cancel_text := "Cancel", on_cancel := Callable()) -> void:
	var s := sheet(host, title, on_cancel)
	var body: VBoxContainer = s.body
	if text != "":
		body.add_child(label(text, BODY, MUTED, "text", true))
	var h := hbox(10)
	body.add_child(h)
	var cancel := button(cancel_text, func():
		s.close.call()
		if on_cancel.is_valid():
			on_cancel.call())
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(cancel)
	var ok := button(ok_text, func():
		s.close.call()
		on_ok.call(), "danger" if danger else "primary")
	ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(ok)


# ---------------------------------------------------------------- small drawn widgets

class CurrencyMark extends Control:
	var kind := "coin"

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0
		if kind == "coin":
			draw_circle(c, r, UiKit.COIN, true, -1.0, true)
			draw_arc(c, r * 0.62, 0, TAU, 24, Color("#fff3c4"), maxf(1.0, r * 0.18), true)
		else:
			var pts := PackedVector2Array([c + Vector2(0, -r), c + Vector2(r * 0.86, -r * 0.2), c + Vector2(0, r), c + Vector2(-r * 0.86, -r * 0.2)])
			draw_colored_polygon(pts, UiKit.GEM)
			draw_line(c + Vector2(-r * 0.86, -r * 0.2), c + Vector2(r * 0.86, -r * 0.2), Color("#c9bcff"), maxf(1.0, r * 0.14), true)


class Avatar extends Control:
	var frame_color := Color(0, 0, 0, 0)
	var level := 0

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0
		var inner := r - (maxf(2.0, r * 0.1) if frame_color.a > 0 else 0.0)
		if frame_color.a > 0:
			draw_circle(c, r, frame_color, true, -1.0, true)
		draw_circle(c, inner, UiKit.FELT_SOFT, true, -1.0, true)
		var px := inner * 1.3
		var tex := Art.piece(Piece.make(Piece.KNIGHT, Piece.BLACK), ceili(px * Art.dpr()), {"black": UiKit.FELT_DARK, "black_outline": UiKit.FELT_SOFT})
		if tex:
			draw_texture_rect(tex, Rect2(c - Vector2(px, px) / 2.0 + Vector2(0, inner * 0.04), Vector2(px, px)), false)
		if level > 0:
			var f := UiKit.font("num")
			var fs := maxi(10, int(r * 0.42))
			var txt := str(level)
			var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + fs * 0.8
			var pill := Rect2(Vector2(c.x - w / 2.0, size.y - fs * 1.2), Vector2(w, fs * 1.3))
			draw_style_box(UiKit.box(UiKit.FELT, 99, UiKit.SURFACE, 2, 0, 0), pill)
			draw_string(f, Vector2(pill.position.x, pill.position.y + fs * 1.02), txt, HORIZONTAL_ALIGNMENT_CENTER, w, fs, UiKit.SURFACE)


## A switch for settings rows.
class Switch extends Button:
	func _init(on := false) -> void:
		toggle_mode = true
		button_pressed = on
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(48, 30)
		flat = true
		toggled.connect(func(_on): queue_redraw())

	func _draw() -> void:
		var h := 28.0
		var r := Rect2(Vector2(0, (size.y - h) / 2.0), Vector2(48, h))
		draw_style_box(UiKit.box(UiKit.FELT if button_pressed else UiKit.SUNK, 99, Color(0, 0, 0, 0), 0, 0, 0), r)
		var kx := r.position.x + (r.size.x - h / 2.0 if button_pressed else h / 2.0)
		draw_circle(Vector2(kx, r.get_center().y), h / 2.0 - 3.0, UiKit.SURFACE, true, -1.0, true)
