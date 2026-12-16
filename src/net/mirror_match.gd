class_name MirrorMatch
extends GameMatch
## The app's copy of an online game. It never runs the rules: every field comes
## from the server's view for this player (Protocol.view_for), so the game
## screen can render it exactly like a local GameMatch. submit() sends the
## command to the server instead of playing it; refusals come back through
## reject() as a "rejected" event.

var my_seat := 0
var sender: Callable            # func(cmd: Dictionary) -> void
var _awaiting := "none"
var _legal: Array[int] = []
var _sent_legal: Array[int] = []       # legal moves held back while a move is in flight
var _in_check := false
var clock_running := true

static var _rank_re: RegEx


static func _static_init() -> void:
	_rank_re = RegEx.create_from_string("^[pnbrqkPNBRQK1-8]{1,8}$")


static func for_seat(cfg: MatchConfig, seat: int) -> MirrorMatch:
	var m := MirrorMatch.new()
	m.config = cfg
	m.my_seat = seat
	m.board = Board.from_fen(Board.START_FEN)
	m.rng = SeededRng.new(1)      # unused: randomness stays on the server
	m.timed = TimeControls.is_timed(cfg.time_control)
	var tc: Dictionary = TimeControls.ALL.get(cfg.time_control, TimeControls.ALL["blitz_5_0"])
	m.clock_ms = [int(tc.base) * 1000, int(tc.base) * 1000]
	m.mode = load(MODE_SCRIPTS.get(cfg.mode, MODE_SCRIPTS.standard)).new()   # fields only; no setup
	m.started = true
	return m


# ---------------------------------------------------------------- GameMatch overrides

func start() -> void:
	pass   # the server starts the game


func awaiting() -> String:
	return "none" if over else _awaiting


func legal_moves() -> Array[int]:
	return _legal.duplicate()


func side_to_move_in_check() -> bool:
	return _in_check


func submit(_seat: int, cmd: Dictionary) -> Dictionary:
	if over:
		return _err("game_over")
	if cmd.get("type", "") == "move":
		if _legal.is_empty():
			return _err("not_your_turn")
		_sent_legal = _legal.duplicate()
		_legal.clear()                     # one move in flight at a time
	if sender.is_valid():
		sender.call(cmd)
	return {"ok": true, "error": "", "pending": true}


## Display only: the shown clock runs down between server updates, but only
## the server decides that time ran out.
func tick(delta_ms: int) -> void:
	if over or not timed or not clock_running:
		return
	elapsed_ms += delta_ms
	clock_ms[turn_seat] = maxi(0, clock_ms[turn_seat] - delta_ms)


func reject(error: String) -> void:
	if _legal.is_empty() and not _sent_legal.is_empty():
		_legal = _sent_legal
	_sent_legal = []
	emit_event({"type": "rejected", "error": error})


# ---------------------------------------------------------------- views

## Takes a server view (and the events that led to it). Returns false, changing
## nothing, if the view is malformed.
func apply(view: Dictionary, events: Array) -> bool:
	if not _valid(view):
		return false
	board = Board.from_fen(view.fen)
	turn_seat = int(view.turn_seat)
	turn_moves = int(view.get("turn_moves", 0))
	turn_number = int(view.get("turn_number", 0))
	started = bool(view.get("started", true))
	over = bool(view.get("over", false))
	var res: Dictionary = view.get("result", {}) if view.get("result") is Dictionary else {}
	result = {"winner_seat": int(res.get("winner_seat", -1)), "reason": str(res.get("reason", ""))}
	timed = bool(view.get("timed", timed))
	clock_running = bool(view.get("clock_running", true))
	var clocks: Array = view.get("clock_ms", []) if view.get("clock_ms") is Array else []
	if clocks.size() == 2:
		clock_ms = [maxi(0, int(clocks[0])), maxi(0, int(clocks[1]))]
	draw_offer = int(view.get("draw_offer", -1))
	_awaiting = str(view.get("awaiting", "none"))
	_in_check = bool(view.get("in_check", false))
	move_log.clear()
	for e in view.moves:
		if e is Dictionary:
			move_log.append({"seat": int(e.get("seat", 0)), "san": str(e.get("san", "")), "uci": str(e.get("uci", ""))})
	_legal.clear()
	_sent_legal = []
	for u in view.get("legal", []):
		var m := _move_from_uci(str(u))
		if m != 0:
			_legal.append(m)
	var caps: Array = view.get("captured", []) if view.get("captured") is Array else []
	for s in 2:
		var taken := {}
		if s < caps.size() and caps[s] is Dictionary:
			for k in caps[s]:
				taken[str(k)] = int(caps[s][k])
		stats.seats[s].captured_types = taken
	if view.get("mode") is Dictionary:
		_apply_mode(view.mode)
	for ev in events:
		if ev is Dictionary and ev.get("type") is String:
			emit_event(ev)
	return true


func _valid(view: Dictionary) -> bool:
	if not (view.get("fen") is String) or not (view.get("moves") is Array):
		return false
	var ts = view.get("turn_seat")
	if not ((ts is int or ts is float) and (int(ts) == 0 or int(ts) == 1)):
		return false
	var parts: PackedStringArray = (view.fen as String).split(" ", false)
	var ranks := parts[0].split("/") if parts.size() > 0 else PackedStringArray()
	if ranks.size() != 8:
		return false
	for r in ranks:
		if not _rank_re.search(r):
			return false
		var n := 0
		for ch in r:
			n += int(ch) if ch.is_valid_int() else 1
		if n != 8:
			return false
	return true


func _move_from_uci(u: String) -> int:
	if u.length() < 4 or u.length() > 5:
		return 0
	var from := Move.sq_from_name(u.substr(0, 2))
	var to := Move.sq_from_name(u.substr(2, 2))
	if from < 0 or to < 0:
		return 0
	var flags := 0
	var promo := 0
	if u.length() == 5:
		promo = Piece.letter_to_type(u[4])
		if promo < Piece.KNIGHT or promo > Piece.QUEEN:
			return 0
		flags |= Move.PROMO
	if board.squares[to] != 0:
		flags |= Move.CAPTURE
	return Move.make(from, to, flags, promo)


func _apply_mode(v: Dictionary) -> void:
	if mode is UnoMode:
		var u: UnoMode = mode
		var mine: Array = []
		for c in v.get("hand", []):
			mine.append(int(c))
		var counts: Array = v.get("hand_counts", [0, 0])
		var theirs: Array = []
		theirs.resize(clampi(int(counts[1 - my_seat]) if counts.size() == 2 else 0, 0, 64))
		theirs.fill(-1)
		u.hands = [mine, theirs] if my_seat == 0 else [theirs, mine]
		u.deck.clear()
		u.deck.resize(clampi(int(v.get("deck_size", 0)), 0, 512))
		u.deck.fill(-1)
		for s in 2:
			u.shield[s] = bool(_at(v, "shield", s, false))
			u.fog_on[s] = bool(_at(v, "fog_on", s, false))
			u.extra_moves[s] = int(_at(v, "extra_moves", s, 0))
			var f = _at(v, "freeze", s, {})
			if f is Dictionary:
				u.freeze[s] = {"type": int(f.get("type", 0)), "turns": int(f.get("turns", 0))}
		u.reverse_turns = int(v.get("reverse_turns", 0))
		u.mirror_by = int(v.get("mirror_by", -1))
		u.card_played = bool(v.get("card_played", false))
		u.moves_left = int(v.get("moves_left", 1))
		u.needs_discard = int(v.get("needs_discard", -1))
		u.storm = bool(v.get("storm", false))
	elif mode is DiceMode:
		var d: DiceMode = mode
		d.die1 = int(v.get("die1", 0))
		d.die2 = int(v.get("die2", 0))
		d.moves_left = int(v.get("moves_left", 0))
		d.piece_type = int(v.get("piece_type", 0))
		d.free = bool(v.get("free", false))
		d.in_check = bool(v.get("in_check", false))
		d.rerolled = bool(v.get("rerolled", false))


static func _at(v: Dictionary, key: String, i: int, fallback):
	var a = v.get(key)
	return a[i] if a is Array and i < a.size() else fallback
