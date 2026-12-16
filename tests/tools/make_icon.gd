extends SceneTree
## Dev tool: renders the app icon (and Android adaptive layers) from the piece art.
##   godot --headless --path . -s tests/tools/make_icon.gd

const FELT := Color("#2c7a57")
const FELT_DARK := Color("#205d42")


func _knight(px: int) -> Image:
	var svg := FileAccess.get_file_as_string("res://assets/pieces/chessnut/wN.svg")
	svg = svg.replace('stroke="#000"', 'stroke="#%s"' % FELT_DARK.to_html(false))
	var img := Image.new()
	img.load_svg_from_string(svg, px / 800.0)
	return img


func _initialize() -> void:
	# full icon: rounded felt square with the knight
	var size := 512
	var icon := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var r := 112.0
	for y in size:
		for x in size:
			var dx := maxf(0.0, maxf(r - x, x - (size - 1 - r)))
			var dy := maxf(0.0, maxf(r - y, y - (size - 1 - r)))
			var d := sqrt(dx * dx + dy * dy)
			icon.set_pixel(x, y, Color(FELT, clampf(r - d + 0.5, 0.0, 1.0)))
	var k := _knight(380)
	icon.blend_rect(k, Rect2i(0, 0, 380, 380), Vector2i(66, 58))
	icon.save_png("res://assets/icon/icon.png")
	# adaptive: background colour + foreground inside the 66% safe zone
	var bg := Image.create(432, 432, false, Image.FORMAT_RGBA8)
	bg.fill(FELT)
	bg.save_png("res://assets/icon/adaptive_bg.png")
	var fg := Image.create(432, 432, false, Image.FORMAT_RGBA8)
	var k2 := _knight(250)
	fg.blend_rect(k2, Rect2i(0, 0, 250, 250), Vector2i(91, 86))
	fg.save_png("res://assets/icon/adaptive_fg.png")
	var mono := Image.create(432, 432, false, Image.FORMAT_RGBA8)
	for y in 250:
		for x in 250:
			var a := k2.get_pixel(x, y).a
			if a > 0:
				mono.set_pixel(x + 91, y + 86, Color(1, 1, 1, a))
	mono.save_png("res://assets/icon/adaptive_mono.png")
	print("icons written")
	quit()
