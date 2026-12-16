class_name CapturedView
extends Control
## The pieces one player has taken, grouped by type with the icons of a group
## overlapping, followed by the material lead ("+3") when that player is ahead.
## It draws inside whatever width it is given (shrinking the icons if needed),
## so it can never make the player strip wider than the screen.

const VALUES := {Piece.PAWN: 1, Piece.KNIGHT: 3, Piece.BISHOP: 3, Piece.ROOK: 5, Piece.QUEEN: 9}
const ORDER := [Piece.PAWN, Piece.KNIGHT, Piece.BISHOP, Piece.ROOK, Piece.QUEEN]

var color := Piece.BLACK          # colour of the captured pieces
var counts := {}                  # piece type -> count
var lead := 0                     # material lead of the capturing player, shown when > 0


func _init() -> void:
	custom_minimum_size = Vector2(0, 18)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


static func material(taken: Dictionary) -> int:
	var total := 0
	for t in VALUES:
		total += int(taken.get(str(t), 0)) * VALUES[t]
	return total


## `taken` uses MatchStats keys (piece type as a string).
func show_captures(taken: Dictionary, of_color: int, p_lead: int) -> void:
	var c := {}
	for t in ORDER:
		var n := int(taken.get(str(t), 0))
		if n > 0:
			c[t] = n
	if c == counts and of_color == color and p_lead == lead:
		return
	counts = c
	color = of_color
	lead = p_lead
	queue_redraw()


func _draw() -> void:
	var s := size.y
	var step := 0.42                 # overlap inside a group, as a share of the icon size
	var gap := 0.3                   # space between groups
	var font: Font = UiKit.font("bold")
	var fs := UiKit.CAPTION
	var lead_text := "+%d" % lead if lead > 0 else ""
	var text_w := font.get_string_size(lead_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 4.0 if lead_text != "" else 0.0
	var units := 0.0
	for t in counts:
		units += 1.0 + (counts[t] - 1) * step + gap
	if units * s + text_w > size.x and units > 0.0:
		s = maxf(8.0, (size.x - text_w) / units)
	var x := 0.0
	var y := (size.y - s) / 2.0
	for t in ORDER:
		if not counts.has(t):
			continue
		var tex := Art.piece(Piece.make(t, color), ceili(s * Art.dpr()))
		for i in counts[t]:
			if tex:
				draw_texture_rect(tex, Rect2(x, y, s, s), false)
			x += s * step
		x += s * (1.0 - step) + s * gap
	if lead_text != "":
		draw_string(font, Vector2(x + 2.0, size.y / 2.0 + fs * 0.36), lead_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiKit.MUTED)
