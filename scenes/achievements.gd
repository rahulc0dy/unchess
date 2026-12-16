extends Control
## Trophies (achievements), grouped by category.


func _ready() -> void:
	var content := UiKit.screen(self, "Trophies", {"tab": "achievements", "wallet": true})
	var list: Array = Services.backend.achievements()
	var unlocked := list.filter(func(a): return int(a.unlocked_at) > 0).size()

	var summary := PanelContainer.new()
	summary.add_theme_stylebox_override("panel", UiKit.box(UiKit.SURFACE, 14, UiKit.LINE, 1, 18, 16))
	var sv := UiKit.vbox(10)
	summary.add_child(sv)
	var sh := UiKit.hbox(8)
	sv.add_child(sh)
	var big := UiKit.label(str(unlocked), 40, UiKit.INK, "display")
	sh.add_child(big)
	var of := UiKit.label("of %d trophies" % list.size(), UiKit.BODY, UiKit.MUTED, "medium")
	of.size_flags_vertical = Control.SIZE_SHRINK_END
	sh.add_child(of)
	sv.add_child(UiKit.progress(unlocked, list.size(), UiKit.FELT, 8))
	content.add_child(summary)

	var cats: Array = []
	for a in list:
		if not a.category in cats:
			cats.append(a.category)
	for cat in cats:
		var mine := list.filter(func(a): return a.category == cat)
		var got := mine.filter(func(a): return int(a.unlocked_at) > 0).size()
		content.add_child(UiKit.section(cat, "%d of %d" % [got, mine.size()]))
		var rows: Array = []
		for a in mine:
			rows.append(_row(a))
		content.add_child(UiKit.group(rows))


func _row(a: Dictionary) -> Control:
	var got := int(a.unlocked_at) > 0
	var tier_col := UiKit.tier_color(a.tier)
	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(40, 40)
	badge.add_theme_stylebox_override("panel", UiKit.box(Color(tier_col, 0.16) if got else UiKit.PAPER, 99, Color(0, 0, 0, 0), 0, 0, 0))
	var ic := UiKit.icon("trophy", 22, tier_col if got else UiKit.FAINT)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	badge.add_child(ic)
	var sub := str(a.text)
	if got:
		var d := Time.get_datetime_dict_from_unix_time(int(a.unlocked_at))
		sub += "\nEarned %d %s %d" % [d.day, ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.month - 1], d.year]
	var trail := UiKit.vbox(2)
	var coins := UiKit.amount("coin", int(a.coins), UiKit.SMALL, "+", UiKit.COIN_INK if got else UiKit.FAINT)
	coins.alignment = BoxContainer.ALIGNMENT_END
	trail.add_child(coins)
	var tl := UiKit.label(str(a.tier), UiKit.CAPTION, tier_col, "medium")
	tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	trail.add_child(tl)
	var row := UiKit.row(badge, str(a.name), sub, trail, Callable(), "bold")
	if not got:
		var title: Label = row.get_meta("text_box").get_child(0)
		title.add_theme_color_override("font_color", UiKit.MUTED)
	if a.has("title"):
		var tb: VBoxContainer = row.get_meta("text_box")
		tb.add_child(UiKit.label("Title: %s" % a.title, UiKit.CAPTION, UiKit.GEM, "medium"))
	return row
