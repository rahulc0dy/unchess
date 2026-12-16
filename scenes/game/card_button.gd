class_name CardButton
extends Button
## One Uno Chess card in the hand: a coloured card with an icon and its name.

const ICONS := {
	Cards.SKIP: "skip-forward", Cards.REVERSE: "arrow-left-right", Cards.SHIELD: "shield",
	Cards.FREEZE: "snowflake", Cards.PAWN_STORM: "arrow-up-from-line", Cards.WILD_PROMOTE: "sparkles",
	Cards.TIME_STEAL: "hourglass", Cards.FOG: "cloud-fog", Cards.MIRROR: "copy",
}
## Card faces tuned for the light UI (white icon and text on top).
const FACE := {
	Cards.SKIP: Color("#c94040"), Cards.REVERSE: Color("#d47a22"), Cards.PLUS2: Color("#3a6fd6"),
	Cards.PLUS4: Color("#26479c"), Cards.SHIELD: Color("#2c8f66"), Cards.FREEZE: Color("#2f93bd"),
	Cards.PAWN_STORM: Color("#9a7b12"), Cards.WILD_PROMOTE: Color("#7f48c7"), Cards.TIME_STEAL: Color("#c0467f"),
	Cards.FOG: Color("#66727a"), Cards.MIRROR: Color("#23898a"),
}

var card := 0
var face_down := false


func _init(p_card := 0, p_face_down := false) -> void:
	card = p_card
	face_down = p_face_down
	custom_minimum_size = Vector2(64, 92)
	focus_mode = Control.FOCUS_NONE
	flat = true
	tooltip_text = "" if face_down else "%s\n%s" % [Cards.NAMES[card], Cards.DESCRIPTIONS[card]]


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if is_pressed() or (is_hovered() and not disabled):
		r.position.y -= 3
	var col: Color = UiKit.FELT_DARK if face_down else FACE.get(card, UiKit.MUTED)
	if disabled and not face_down:
		col = col.lerp(UiKit.PAPER, 0.55)
	draw_style_box(UiKit.box(col, 10, Color(UiKit.INK, 0.12), 1, 0, 0), r)
	if face_down:
		draw_style_box(UiKit.box(Color(0, 0, 0, 0), 6, Color(UiKit.SURFACE, 0.35), 2, 0, 0), r.grow(-6))
		return
	var fg := Color(UiKit.SURFACE, 0.65 if disabled else 1.0)
	var top := r.position + Vector2(r.size.x / 2.0, r.size.y * 0.36)
	if card == Cards.PLUS2 or card == Cards.PLUS4:
		var f := UiKit.font("display")
		var fs := int(r.size.x * 0.4)
		draw_string(f, Vector2(r.position.x, top.y + fs * 0.36), "+2" if card == Cards.PLUS2 else "+4", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs, fg)
	else:
		var s := r.size.x * 0.42
		var tex := Art.icon(ICONS.get(card, "star"), s)
		if tex:
			draw_texture_rect(tex, Rect2(top - Vector2(s, s) / 2.0, Vector2(s, s)), false, fg)
	var words: PackedStringArray = Cards.NAMES[card].split(" ")
	var f2 := UiKit.font("medium")
	var fs2 := 10
	var y := r.position.y + r.size.y * 0.68
	if words.size() > 2:
		words = PackedStringArray([" ".join(words.slice(0, words.size() - 1)), words[-1]])
	for w in words:
		draw_string(f2, Vector2(r.position.x + 2, y), w, HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 4, fs2, fg)
		y += fs2 + 2
