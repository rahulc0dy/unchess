class_name BoardView
extends Control
## Draws a GameMatch board and turns clicks/drags into move requests.
## It never changes the match itself: it emits signals the screen turns into commands.

signal move_requested(uci: String)
signal square_picked(sq: int)          # used while `pick_mode` is on (Wild Promote target)
signal promotion_requested(base_uci: String, color: int)   # screen asks which piece, then sends the move

var gm: GameMatch
var flipped := false
var interactive := false
var legal: Array[int] = []
var hidden_color := -1                 # Fog of War: pieces of this colour are not drawn
var pick_mode := false
var pick_squares: Array[int] = []
var board_colors := {"light": Color("#e9eddf"), "dark": Color("#7c9f6a")}
var piece_colors := {}

var _selected := -1
var _drag_from := -1
var _drag_pos := Vector2.ZERO
var _last_from := -1
var _last_to := -1
var _anim := {}                        # {piece, from, to, t}
var _anim_tween: Tween


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(160, 160)


func set_match(p_gm: GameMatch) -> void:
	gm = p_gm
	queue_redraw()


func set_cosmetics(board_id: String, pieces_id: String) -> void:
	board_colors = Cosmetics.colors(board_id, "board")
	piece_colors = Cosmetics.colors(pieces_id, "pieces")
	queue_redraw()


func set_legal(moves: Array[int], can_move: bool) -> void:
	legal = moves
	interactive = can_move
	if not can_move:
		_selected = -1
		_drag_from = -1
	queue_redraw()


func note_move(uci: String, piece: int) -> void:
	if uci.length() < 4:          # hidden by Fog of War (online): nothing to show
		_last_from = -1
		_last_to = -1
		queue_redraw()
		return
	_last_from = Move.sq_from_name(uci.substr(0, 2))
	_last_to = Move.sq_from_name(uci.substr(2, 2))
	if _anim_tween and _anim_tween.is_valid():
		_anim_tween.kill()
	_anim = {"piece": piece, "from": _last_from, "to": _last_to, "t": 0.0}
	_anim_tween = create_tween()
	_anim_tween.tween_method(_set_anim_t, 0.0, 1.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_anim_tween.tween_callback(func(): _anim = {}; queue_redraw())


func _set_anim_t(v: float) -> void:
	if not _anim.is_empty():
		_anim.t = v
	queue_redraw()


# ---------------------------------------------------------------- geometry

func _cell() -> float:
	return minf(size.x, size.y) / 8.0


func _origin() -> Vector2:
	var c := _cell() * 8.0
	return Vector2((size.x - c) / 2.0, (size.y - c) / 2.0)


func sq_rect(sq: int) -> Rect2:
	var f := sq % 8
	var r := sq / 8
	var col := 7 - f if flipped else f
	var row := r if flipped else 7 - r
	var c := _cell()
	return Rect2(_origin() + Vector2(col * c, row * c), Vector2(c, c))


func sq_at(pos: Vector2) -> int:
	var c := _cell()
	var p := pos - _origin()
	if p.x < 0 or p.y < 0 or p.x >= c * 8 or p.y >= c * 8:
		return -1
	var col := int(p.x / c)
	var row := int(p.y / c)
	var f := 7 - col if flipped else col
	var r := row if flipped else 7 - row
	return r * 8 + f


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if gm == null or _cell() < 4.0:
		return
	var b := gm.board
	var c := _cell()
	var font := UiKit.font("bold")
	for sq in 64:
		var rect := sq_rect(sq)
		var light := (sq % 8 + sq / 8) % 2 == 1
		var base: Color = board_colors.light if light else board_colors.dark
		draw_rect(rect, base)
		if sq == _last_from or sq == _last_to:
			draw_rect(rect, Color(1.0, 0.86, 0.25, 0.42))
		if sq == _selected:
			draw_rect(rect, Color(UiKit.FELT, 0.45))
		if pick_mode and sq in pick_squares:
			draw_rect(rect, Color(UiKit.GEM, 0.28))
			draw_rect(rect.grow(-2), UiKit.GEM, false, 3.0)
	# check: a soft red disc under the king
	for color in [Piece.WHITE, Piece.BLACK]:
		if color == hidden_color:
			continue
		if b.in_check(color):
			var k := b.king_sq(color)
			if k >= 0:
				var r := sq_rect(k)
				draw_circle(r.get_center(), c * 0.47, Color(UiKit.DANGER, 0.55), true, -1.0, true)
	# coordinates in the opposite square colour
	var fs := maxi(8, int(c * 0.2))
	var o := _origin()
	for sq in 64:
		var r := sq_rect(sq)
		if r.end.y > o.y + c * 7.5:   # bottom row: file letters
			draw_string(font, Vector2(r.end.x - fs * 0.75, r.end.y - fs * 0.25), Move.FILES[sq % 8], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, _coord_color(sq))
		if r.position.x < o.x + c * 0.5:   # left column: rank numbers
			draw_string(font, r.position + Vector2(fs * 0.25, fs * 1.0), str(sq / 8 + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, _coord_color(sq))
	# legal targets (an occupied hidden square looks empty under Fog of War)
	var targets := _targets_from(_drag_from if _drag_from >= 0 else _selected)
	for t in targets:
		var r := sq_rect(t)
		var occ := b.squares[t]
		if occ != 0 and Piece.color_of(occ) != hidden_color:
			draw_arc(r.get_center(), c * 0.44, 0, TAU, 40, Color(UiKit.INK, 0.22), c * 0.08, true)
		else:
			draw_circle(r.get_center(), c * 0.16, Color(UiKit.INK, 0.2), true, -1.0, true)
	# pieces
	for sq in 64:
		var p := b.squares[sq]
		if p == 0 or Piece.color_of(p) == hidden_color:
			continue
		if sq == _drag_from:
			continue
		if not _anim.is_empty() and sq == _anim.to:
			continue
		_draw_piece(p, sq_rect(sq).get_center(), c)
	if not _anim.is_empty() and b.squares[_anim.to] != 0 and Piece.color_of(b.squares[_anim.to]) != hidden_color:
		var from_c := sq_rect(_anim.from).get_center()
		var to_c := sq_rect(_anim.to).get_center()
		_draw_piece(b.squares[_anim.to], from_c.lerp(to_c, ease(_anim.t, 0.4)), c)
	if _drag_from >= 0 and b.squares[_drag_from] != 0:
		# lifted above the finger
		_draw_piece(b.squares[_drag_from], _drag_pos - Vector2(0, c * 0.45), c * 1.25)
	if hidden_color >= 0:
		draw_rect(Rect2(_origin(), Vector2(c * 8, c * 8)), Color(UiKit.INK, 0.06))


func _coord_color(sq: int) -> Color:
	var light := (sq % 8 + sq / 8) % 2 == 1
	var other: Color = board_colors.dark if light else board_colors.light
	return Color(other, 0.95)


func _draw_piece(p: int, center: Vector2, c: float) -> void:
	var px := ceili(c * 0.92 * Art.dpr())
	var tex := Art.piece(p, px, piece_colors)
	if tex == null:
		return
	var s := c * 0.92
	draw_texture_rect(tex, Rect2(center - Vector2(s, s) / 2.0, Vector2(s, s)), false)


func _targets_from(sq: int) -> Array[int]:
	var out: Array[int] = []
	if sq < 0 or not interactive:
		return out
	for m in legal:
		if Move.from_sq(m) == sq:
			out.append(Move.to_sq(m))
	return out


# ---------------------------------------------------------------- input

func _gui_input(event: InputEvent) -> void:
	if gm == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var sq := sq_at(event.position)
		if event.pressed:
			if pick_mode:
				if sq in pick_squares:
					square_picked.emit(sq)
				return
			if not interactive or sq < 0:
				return
			if _selected >= 0 and sq in _targets_from(_selected):
				_try_move(_selected, sq)
				return
			if not _targets_from(sq).is_empty():
				_selected = sq
				_drag_from = sq
				_drag_pos = event.position
			else:
				_selected = -1
			queue_redraw()
		else:
			if _drag_from >= 0:
				var from := _drag_from
				_drag_from = -1
				if sq >= 0 and sq != from and sq in _targets_from(from):
					_try_move(from, sq)
				queue_redraw()
	elif event is InputEventMouseMotion and _drag_from >= 0:
		_drag_pos = event.position
		queue_redraw()


func _try_move(from: int, to: int) -> void:
	_selected = -1
	_drag_from = -1
	var promos: Array = []
	for m in legal:
		if Move.from_sq(m) == from and Move.to_sq(m) == to:
			if Move.promo(m) != 0:
				promos.append(Move.promo(m))
			else:
				move_requested.emit(Move.to_uci(m))
				return
	if not promos.is_empty():
		_ask_promotion(Move.sq_name(from) + Move.sq_name(to), Piece.color_of(gm.board.squares[from]))


func _ask_promotion(base_uci: String, color: int) -> void:
	queue_redraw()
	promotion_requested.emit(base_uci, color)
