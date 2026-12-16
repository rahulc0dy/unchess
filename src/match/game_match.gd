class_name GameMatch
extends RefCounted
## The single authority for one game. Controllers (UI, AI, later the network)
## send plain-Dictionary commands to submit(); everything that happens comes
## back as plain-Dictionary events on `event`. Nothing here touches scenes,
## so the same code can run on a headless server.

signal event(ev: Dictionary)

const MODE_SCRIPTS := {
	"standard": "res://src/match/standard_mode.gd",
	"dice": "res://src/match/dice_mode.gd",
	"uno": "res://src/match/uno_mode.gd",
}

var config: MatchConfig
var board: Board
var rng: SeededRng
var mode: ModeHandler
var stats := MatchStats.new()
var clock_ms: Array[int] = [0, 0]
var increment_ms := 0
var timed := true          # false for "No clock": clocks never run and nobody loses on time
var over := false
var started := false
var result := {"winner_seat": -1, "reason": ""}
var move_log: Array[Dictionary] = []
var event_log: Array[Dictionary] = []
var turn_seat := 0
var turn_moves := 0
var turn_number := 0
var last_mover_seat := -1
var last_move := 0
var draw_offer := -1
var elapsed_ms := 0
var time_used_ms: Array[int] = [0, 0]


static func create(cfg: MatchConfig) -> GameMatch:
	var gm := GameMatch.new()
	gm.config = cfg
	gm.board = Board.from_fen(cfg.start_fen if cfg.start_fen != "" else Board.START_FEN)
	gm.rng = SeededRng.new(cfg.seed)
	var tc: Dictionary = TimeControls.ALL.get(cfg.time_control, TimeControls.ALL["blitz_5_0"])
	gm.clock_ms = [tc.base * 1000, tc.base * 1000]
	gm.increment_ms = tc.inc * 1000
	gm.timed = int(tc.base) > 0
	gm.mode = load(MODE_SCRIPTS.get(cfg.mode, MODE_SCRIPTS.standard)).new()
	gm.mode.setup(gm)
	return gm


## Begin play (separate from create so listeners can connect first).
func start() -> void:
	if started:
		return
	started = true
	_begin_turn(seat_for_color(board.side))


# ---------------------------------------------------------------- seats / colours

func color_for_seat(seat: int) -> int:
	return 1 - seat if mode.swapped() else seat


func seat_for_color(color: int) -> int:
	return 1 - color if mode.swapped() else color


func current_seat() -> int:
	return turn_seat


## "move" | "discard" | "none"
func awaiting() -> String:
	if over or not started:
		return "none"
	var a := mode.awaiting(self)
	return a if a != "" else "move"


## Is the side to move in check? (An online copy answers from the server's view.)
func side_to_move_in_check() -> bool:
	return board.in_check(board.side)


func legal_moves() -> Array[int]:
	if awaiting() != "move":
		return []
	return mode.filter_moves(self, board.legal_moves(mode.move_options(self)))


# ---------------------------------------------------------------- commands

func submit(seat: int, cmd: Dictionary) -> Dictionary:
	if over:
		return _err("game_over")
	if not started:
		return _err("not_started")
	var type: String = cmd.get("type", "")
	match type:
		"resign":
			end_game(1 - seat, "resign")
			return _ok()
		"offer_draw":
			draw_offer = seat
			emit_event({"type": "draw_offered", "seat": seat})
			return _ok()
		"accept_draw":
			if draw_offer != 1 - seat:
				return _err("no_offer")
			end_game(-1, "agreement")
			return _ok()
		"decline_draw":
			draw_offer = -1
			emit_event({"type": "draw_declined", "seat": seat})
			return _ok()
		"move":
			if seat != turn_seat:
				return _err("not_your_turn")
			if awaiting() != "move":
				return _err("not_awaiting_move")
			var uci: String = cmd.get("uci", "")
			for m in legal_moves():
				if Move.to_uci(m) == uci:
					apply_move(m)
					return _ok()
			return _err("illegal")
		_:
			if seat != turn_seat and type != "discard":
				return _err("not_your_turn")
			return mode.handle_command(self, seat, cmd)


## Play a validated move for the current seat and run the turn logic.
func apply_move(m: int) -> void:
	var seat := turn_seat
	var mover_color := board.side
	var moved := board.squares[Move.from_sq(m)]
	var captured := board.captured_by(m)
	var san := board.san(m, mode.move_options(self))
	board.make_move(m)
	stats.on_move(seat, m, moved, captured)
	turn_moves += 1
	last_mover_seat = seat
	last_move = m
	draw_offer = -1
	var uci := Move.to_uci(m)
	move_log.append({"seat": seat, "uci": uci, "san": san})
	emit_event({"type": "moved", "seat": seat, "uci": uci, "san": san, "capture": captured, "piece": moved})
	var gives_check := board.in_check(board.side)
	var again := mode.after_move(self, m)
	stats.track_material(board)
	if over:
		return
	if again and not gives_check and _color_can_move(mover_color):
		board.set_side(mover_color)
		emit_event({"type": "extra_move", "seat": seat})
	else:
		end_turn()


## True if `color` would have a legal move (mode filters applied) were it to move now.
func _color_can_move(color: int) -> bool:
	var saved := board
	var probe := board.clone()
	probe.set_side(color)
	board = probe   # mode hooks read gm.board
	var ok := not legal_moves().is_empty()
	board = saved
	return ok


## A card or effect that replaced the chess move (e.g. Wild Promote on `sq`).
func record_special_move(label: String, sq := -1) -> void:
	turn_moves += 1
	last_mover_seat = turn_seat
	if sq >= 0:
		last_move = sq | (sq << 6)   # mate credit goes to the piece now on sq
		board.halfmove = 0
	stats.seats[turn_seat].moves += 1
	move_log.append({"seat": turn_seat, "uci": "", "san": label})
	emit_event({"type": "moved", "seat": turn_seat, "uci": "", "san": label, "capture": 0, "piece": 0})
	end_turn()


func end_turn() -> void:
	if over:
		return
	clock_ms[turn_seat] += increment_ms
	if mode.on_turn_end(self):
		pass_turn()


func pass_turn() -> void:
	if over:
		return
	_begin_turn(mode.next_seat(self, turn_seat))


## The current seat loses this turn without moving.
func skip_turn(reason: String) -> void:
	emit_event({"type": "turn_skipped", "seat": turn_seat, "reason": reason})
	end_turn()


func _begin_turn(seat: int) -> void:
	turn_seat = seat
	turn_moves = 0
	turn_number += 1
	var color := color_for_seat(seat)
	if board.side != color:
		board.set_side(color)
	var st := board.status()
	if st != "ongoing":
		if st == "checkmate":
			var winner := last_mover_seat if last_mover_seat >= 0 else 1 - seat
			if last_move != 0:
				stats.seats[winner].mate_piece = Piece.type_of(board.squares[Move.to_sq(last_move)])
			end_game(winner, "checkmate")
		else:
			end_game(-1, st)
		return
	emit_event({"type": "turn_started", "seat": seat, "color": color})
	mode.on_turn_start(self)


# ---------------------------------------------------------------- clocks / end

func tick(delta_ms: int) -> void:
	if over or not started:
		return
	elapsed_ms += delta_ms
	time_used_ms[turn_seat] += delta_ms
	if not timed:
		return
	clock_ms[turn_seat] -= delta_ms
	if clock_ms[turn_seat] <= 0:
		clock_ms[turn_seat] = 0
		var opp := 1 - turn_seat
		if board.has_mating_material(color_for_seat(opp)):
			end_game(opp, "timeout")
		else:
			end_game(-1, "timeout")


func end_game(winner_seat: int, reason: String) -> void:
	if over:
		return
	over = true
	result = {"winner_seat": winner_seat, "reason": reason}
	mode.on_game_over(self)
	emit_event({"type": "game_over", "winner_seat": winner_seat, "reason": reason})


func emit_event(ev: Dictionary) -> void:
	event_log.append(ev)
	event.emit(ev)


func snapshot() -> Dictionary:
	return {
		"config": config.to_dict(),
		"fen": board.to_fen(),
		"clock_ms": clock_ms.duplicate(),
		"timed": timed,
		"turn_seat": turn_seat,
		"awaiting": awaiting(),
		"over": over,
		"result": result.duplicate(),
		"moves": move_log.duplicate(true),
		"mode": mode.snapshot(),
	}


func _ok() -> Dictionary:
	return {"ok": true, "error": ""}


func _err(e: String) -> Dictionary:
	return {"ok": false, "error": e}
