class_name Art
extends RefCounted
## Vector art rendered at the screen's real pixel density, so icons and pieces
## stay sharp on any phone. SVGs ship as-is (import mode "keep") and are
## rasterised on demand, then cached per pixel size.

const PIECE_FILES := {1: "P", 2: "N", 3: "B", 4: "R", 5: "Q", 6: "K"}
const DEFAULT_SKIN := {
	"white": Color("#ffffff"), "white_outline": Color("#000000"),
	"black": Color("#000000"), "black_outline": Color("#f2f2f2"),
}

static var _cache := {}


## Screen pixels per layout unit (dp). 1.0 headless or on a 1:1 window.
static func dpr() -> float:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return 1.0
	var visible := tree.root.get_visible_rect().size
	if visible.x <= 0:
		return 1.0
	return clampf(float(tree.root.size.x) / visible.x, 1.0, 4.0)


static func svg(path: String, base_size: float, px: int, swaps := {}) -> Texture2D:
	var key := "%s|%d|%s" % [path, px, str(swaps)]
	if _cache.has(key):
		return _cache[key]
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("Art: missing SVG " + path)
		return null
	for k in swaps:
		text = text.replace(k, swaps[k])
	var img := Image.new()
	if img.load_svg_from_string(text, float(px) / base_size) != OK:
		push_error("Art: cannot render " + path)
		return null
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## A Lucide line icon, white (tint it with modulate or the button's icon colours).
static func icon(name: String, dp := 24.0) -> Texture2D:
	return svg("res://assets/icons/%s.svg" % name, 24.0, maxi(8, ceili(dp * dpr())), {"currentColor": "#ffffff"})


## A Chessnut piece at `px` pixels, recoloured with a cosmetic skin.
static func piece(p: int, px: int, skin := {}) -> Texture2D:
	var white := Piece.color_of(p) == Piece.WHITE
	var file: String = ("w" if white else "b") + PIECE_FILES.get(Piece.type_of(p), "P")
	var s: Dictionary = DEFAULT_SKIN.merged(skin, true)
	var swaps := {}
	if white:
		swaps = {'fill="#fff"': 'fill="#%s"' % Color(s.white).to_html(false),
			'stroke="#000"': 'stroke="#%s"' % Color(s.white_outline).to_html(false)}
	else:
		swaps = {"<svg ": '<svg fill="#%s" ' % Color(s.black).to_html(false),
			"#f2f2f2": "#" + Color(s.black_outline).to_html(false)}
	return svg("res://assets/pieces/chessnut/%s.svg" % file, 800.0, maxi(8, px), swaps)


## Pieces sized in dp (for TextureRects and buttons).
static func piece_dp(p: int, dp: float, skin := {}) -> Texture2D:
	return piece(p, ceili(dp * dpr()), skin)


## One die face with pips, drawn on any CanvasItem.
static func draw_die(ci: CanvasItem, rect: Rect2, value: int, face: Color, pip: Color, border := Color(0, 0, 0, 0)) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = face
	sb.set_corner_radius_all(int(rect.size.x * 0.2))
	sb.anti_aliasing = true
	if border.a > 0:
		sb.border_color = border
		sb.set_border_width_all(maxi(1, int(rect.size.x * 0.03)))
	ci.draw_style_box(sb, rect)
	var c := rect.get_center()
	var d := rect.size.x * 0.26
	var r := rect.size.x * 0.085
	var spots := {
		1: [Vector2.ZERO],
		2: [Vector2(-1, -1), Vector2(1, 1)],
		3: [Vector2(-1, -1), Vector2.ZERO, Vector2(1, 1)],
		4: [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)],
		5: [Vector2(-1, -1), Vector2(1, -1), Vector2.ZERO, Vector2(-1, 1), Vector2(1, 1)],
		6: [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 0), Vector2(1, 0), Vector2(-1, 1), Vector2(1, 1)],
	}
	for s in spots.get(clampi(value, 1, 6), []):
		ci.draw_circle(c + s * d, r, pip, true, -1.0, true)
