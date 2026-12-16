class_name AIController
extends Node
## Drives one seat of a GameMatch with ChessAI. Searches on a worker thread
## (on a cloned board) and submits through the same command API a human or a
## network peer uses.

const MIN_THINK_MS := 350
## Pause before each move when a person is watching, so the move can be followed.
const HUMAN_PACE_MS := 1000

## Shortest time between the computer's turn starting and its command. Callers
## playing against a person raise it (see pace_for_people); AI-only games keep it short.
var min_think_ms := MIN_THINK_MS

var gm: GameMatch
var seat := 1
var difficulty := 1
var rng: SeededRng
var _thread: Thread
var _busy := false
var _token := ""


## Wait about a second (varied a little, so it feels less mechanical) before every command.
func pace_for_people() -> void:
	min_think_ms = HUMAN_PACE_MS


func _pause_ms() -> int:
	return int(min_think_ms * randf_range(0.85, 1.25)) if min_think_ms > MIN_THINK_MS else min_think_ms


func setup(p_gm: GameMatch, p_seat: int, p_difficulty: int) -> void:
	gm = p_gm
	seat = p_seat
	difficulty = p_difficulty
	# own rng: the AI must never consume the match rng (keeps dice/decks reproducible)
	rng = SeededRng.new(gm.config.seed * 31 + seat + 1)
	gm.event.connect(_on_event)


## Synchronous decision used by tests/headless play and by the threaded path.
static func decide(p_gm: GameMatch, p_seat: int, p_difficulty: int, p_rng: SeededRng) -> Dictionary:
	if p_gm.over or p_gm.current_seat() != p_seat:
		return {}
	match p_gm.awaiting():
		"discard":
			return {"type": "discard", "index": ChessAI.choose_discard(p_gm, p_seat)}
		"move":
			var card := ChessAI.choose_card(p_gm, p_seat, p_difficulty, p_rng)
			if not card.is_empty():
				return card
			var depth := maxi(1, ChessAI.depth_for(p_difficulty) - p_gm.mode.ai_depth_penalty(p_gm, p_seat))
			var m := ChessAI.choose_move(p_gm.board, p_gm.legal_moves(), depth, p_rng, ChessAI.NOISE[p_difficulty], ChessAI.NODE_BUDGET[p_difficulty])
			return {"type": "move", "uci": Move.to_uci(m)} if m != 0 else {}
	return {}


func _on_event(_ev: Dictionary) -> void:
	_maybe_act.call_deferred()


func kick() -> void:
	_maybe_act.call_deferred()


func _state_token() -> String:
	return "%d:%d:%s" % [gm.turn_number, gm.turn_moves, gm.awaiting()]


func _maybe_act() -> void:
	if gm == null or gm.over or _busy or gm.current_seat() != seat:
		return
	var aw := gm.awaiting()
	if aw == "discard":
		_busy = true
		await get_tree().create_timer(_pause_ms() / 1000.0).timeout
		_busy = false
		if is_inside_tree() and not gm.over and gm.awaiting() == "discard" and gm.current_seat() == seat:
			gm.submit(seat, {"type": "discard", "index": ChessAI.choose_discard(gm, seat)})
		return
	if aw != "move":
		return
	var card := ChessAI.choose_card(gm, seat, difficulty, rng)
	if not card.is_empty():
		_busy = true
		await get_tree().create_timer(_pause_ms() / 1000.0).timeout
		_busy = false
		if is_inside_tree() and not gm.over and gm.current_seat() == seat:
			var r := gm.submit(seat, card)
			if r.ok:
				return   # events from the card re-trigger _maybe_act for the move
	_start_search()


func _start_search() -> void:
	_busy = true
	_token = _state_token()
	var board := gm.board.clone()
	var candidates := gm.legal_moves()
	var depth := maxi(1, ChessAI.depth_for(difficulty) - gm.mode.ai_depth_penalty(gm, seat))
	var think_rng := SeededRng.new(rng.next_u32())
	var started := Time.get_ticks_msec()
	_thread = Thread.new()
	_thread.start(func():
		var m := ChessAI.choose_move(board, candidates, depth, think_rng, ChessAI.NOISE[difficulty], ChessAI.NODE_BUDGET[difficulty])
		_on_searched.call_deferred(m, started))


func _on_searched(m: int, started: int) -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	var wait := _pause_ms() - (Time.get_ticks_msec() - started)
	if wait > 0 and is_inside_tree():
		await get_tree().create_timer(wait / 1000.0).timeout
	_busy = false
	if not is_inside_tree() or gm.over or _state_token() != _token:
		_maybe_act.call_deferred()
		return
	if m == 0:
		return   # nothing to play; the next game event re-triggers the controller
	gm.submit(seat, {"type": "move", "uci": Move.to_uci(m)})


func _exit_tree() -> void:
	if gm and gm.event.is_connected(_on_event):
		gm.event.disconnect(_on_event)
	if _thread and _thread.is_started():
		_thread.wait_to_finish()
		_thread = null
