extends Control
## Cosmetics shop: buy with coins, then use. Gem items are "coming soon".

const TABS := [["board", "Boards"], ["pieces", "Pieces"], ["frame", "Frames"], ["premium", "Premium"]]

var tab := "board"


func _ready() -> void:
	_build()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	var content := UiKit.screen(self, "Shop", {"tab": "shop", "wallet": true})
	content.add_child(UiKit.segmented(TABS, tab, func(t): tab = t; _build()))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	content.add_child(grid)
	for it in Services.backend.shop():
		var premium: bool = it.get("coming_soon", false)
		if (tab == "premium" and premium) or (not premium and it.type == tab):
			grid.add_child(_item(it))
	if tab == "premium":
		content.add_child(UiKit.label("Gem items arrive with the online version.", UiKit.SMALL, UiKit.MUTED, "text", true))


func _item(it: Dictionary) -> Control:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var equipped: bool = it.equipped
	p.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 14, UiKit.FELT if equipped else UiKit.LINE, 2 if equipped else 1, 10, 10))
	var v := UiKit.vbox(8)
	p.add_child(v)
	var prev := _Preview.new()
	prev.item = it
	prev.custom_minimum_size = Vector2(0, 88)
	v.add_child(prev)
	var name := UiKit.label(str(it.name), UiKit.BODY, UiKit.INK, "bold")
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(name)
	if it.get("coming_soon", false):
		var h := UiKit.hbox(6)
		h.add_child(UiKit.amount("gem", int(it.cost_gems), UiKit.SMALL))
		h.add_child(UiKit.label("Coming soon", UiKit.SMALL, UiKit.MUTED))
		h.custom_minimum_size.y = 40
		v.add_child(h)
	elif equipped:
		var h := UiKit.hbox(6)
		h.custom_minimum_size.y = 40
		h.add_child(UiKit.icon("check", 18, UiKit.FELT))
		h.add_child(UiKit.label("In use", UiKit.BODY, UiKit.FELT, "medium"))
		v.add_child(h)
	elif it.owned:
		var b := UiKit.button("Use", func(): _equip(it.id))
		b.custom_minimum_size.y = 40
		v.add_child(b)
	elif int(it.cost_coins) >= 0:
		var b := UiKit.button(UiKit.format_int(int(it.cost_coins)), func(): _buy(it), "primary", "coins")
		b.custom_minimum_size.y = 40
		b.add_theme_font_override("font", UiKit.font("num"))
		v.add_child(b)
	else:
		var h := UiKit.hbox(6)
		h.custom_minimum_size.y = 40
		h.add_child(UiKit.icon("lock", 16, UiKit.FAINT))
		h.add_child(UiKit.label(str(it.get("unlock", "")), UiKit.SMALL, UiKit.MUTED, "text", true))
		v.add_child(h)
	return p


func _buy(it: Dictionary) -> void:
	var coins := int(Services.backend.profile().user.coins)
	if coins < int(it.cost_coins):
		UiKit.toast(self, "You need %s more coins" % UiKit.format_int(int(it.cost_coins) - coins), "bad")
		return
	UiKit.confirm(self, "Buy %s?" % it.name, "It costs %s of your %s coins and is used right away." % [UiKit.format_int(int(it.cost_coins)), UiKit.format_int(coins)],
		"Buy for %s" % UiKit.format_int(int(it.cost_coins)), func():
			var r: Dictionary = await Services.backend.buy(it.id)
			if r.ok:
				await Services.backend.equip(it.id)
				Services.sfx.play("reward")
				_build()
				UiKit.toast(self, "Bought %s" % it.name, "good")
			else:
				UiKit.toast(self, "Couldn't buy %s" % it.name, "bad"))


func _equip(id: String) -> void:
	await Services.backend.equip(id)
	_build()


class _Preview extends Control:
	var item: Dictionary

	func _draw() -> void:
		var cols: Dictionary = item.colors
		match item.type:
			"board":
				var c := size.y / 2.0
				var n := int(ceil(size.x / c))
				for i in n * 2:
					var x := i % n
					var y := i / n
					var light := (x + y) % 2 == 0
					var w := minf(c, size.x - x * c)
					draw_rect(Rect2(x * c, y * c, w, c), Color(cols.light if light else cols.dark))
			"pieces":
				draw_rect(Rect2(Vector2.ZERO, size), UiKit.SUNK)
				var s := minf(size.y * 0.86, size.x / 3.0)
				var types := [Piece.make(Piece.KING, Piece.WHITE), Piece.make(Piece.QUEEN, Piece.BLACK), Piece.make(Piece.KNIGHT, Piece.WHITE)]
				for i in 3:
					var tex := Art.piece(types[i], ceili(s * Art.dpr()), cols)
					var x := size.x / 2.0 + (i - 1) * s * 0.95 - s / 2.0
					if tex:
						draw_texture_rect(tex, Rect2(Vector2(x, (size.y - s) / 2.0), Vector2(s, s)), false)
			"frame":
				var r := size.y * 0.42
				var c := size / 2.0
				var fc := Color(cols.get("frame", "#00000000"))
				if fc.a > 0:
					draw_circle(c, r, fc, true, -1.0, true)
				draw_circle(c, r - (r * 0.12 if fc.a > 0 else 0.0), UiKit.FELT_SOFT, true, -1.0, true)
				var px := r * 1.25
				var tex := Art.piece(Piece.make(Piece.KNIGHT, Piece.BLACK), ceili(px * Art.dpr()), {"black": UiKit.FELT_DARK, "black_outline": UiKit.FELT_SOFT})
				if tex:
					draw_texture_rect(tex, Rect2(c - Vector2(px, px) / 2.0, Vector2(px, px)), false)
			_:
				draw_rect(Rect2(Vector2.ZERO, size), Color(UiKit.GEM, 0.12))
				var s2 := size.y * 0.4
				var c2 := size / 2.0
				var pts := PackedVector2Array([c2 + Vector2(0, -s2), c2 + Vector2(s2 * 0.86, -s2 * 0.2), c2 + Vector2(0, s2), c2 + Vector2(-s2 * 0.86, -s2 * 0.2)])
				draw_colored_polygon(pts, UiKit.GEM)
