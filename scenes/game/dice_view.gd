class_name DiceView
extends Control
## The two Dice Chess dice. While `rolling`, the faces tumble.

var die1 := 0
var die2 := 0
var rolling := false


func _init() -> void:
	custom_minimum_size = Vector2(108, 50)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_d: float) -> void:
	if rolling:
		queue_redraw()


func _draw() -> void:
	var s := minf(size.y, (size.x - 8) / 2.0)
	for i in 2:
		var v := (die1 if i == 0 else die2)
		if rolling:
			v = randi_range(1, 6)
		var rect := Rect2(Vector2(i * (s + 8), (size.y - s) / 2.0), Vector2(s, s))
		if rolling:
			var wob := sin(Time.get_ticks_msec() / 40.0 + i) * s * 0.06
			rect.position.y += wob
		if v <= 0:
			draw_style_box(UiKit.box(UiKit.SUNK, int(s * 0.2), UiKit.LINE, 1, 0, 0), rect)
		else:
			Art.draw_die(self, rect, v, UiKit.SURFACE, UiKit.INK, UiKit.LINE)
