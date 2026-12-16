class_name NetRoom
extends RefCounted
## One friend game on the server: who sits where, the real GameMatch, and the
## events waiting to be sent. Seats never come from clients; the server maps a
## connection's guest to a seat here.

var code := ""
var mode := "standard"
var tc := "blitz_5_0"
var guests: Array[String] = ["", ""]      # guest id per seat ("" = empty)
var names: Array[String] = ["", ""]
var state := "waiting"                    # waiting | playing | over
var gm: GameMatch
var hidden_for: Array[int] = []           # per move_log entry: the seat it is hidden from, or -1
var pending: Array = []                   # [{ev, hidden}] since the last flush
var expires_ms := 0                       # waiting rooms and finished rooms expire
var away_until: Array[int] = [0, 0]       # disconnect grace deadline per seat (0 = present)
var rematch: Array[bool] = [false, false]
var draw_offers: Array[int] = [0, 0]
var games := 0
var first_move_by := 0                    # before the clocks run: abort if nobody moves by then
var _turn_key := ""


func seat_of(guest_id: String) -> int:
	if guest_id == "":
		return -1
	return guests.find(guest_id)


func other(seat: int) -> int:
	return 1 - seat


## Starts a game with a secret seed. Seat 0 plays White.
func start_game(seed: int) -> void:
	var cfg := MatchConfig.new()
	cfg.mode = mode
	cfg.time_control = tc
	cfg.seed = seed
	cfg.rated = false
	cfg.players = [
		{"kind": "remote", "name": names[0], "difficulty": 1},
		{"kind": "remote", "name": names[1], "difficulty": 1},
	]
	gm = GameMatch.create(cfg)
	hidden_for.clear()
	pending.clear()
	rematch = [false, false]
	draw_offers = [0, 0]
	gm.event.connect(_on_event)
	gm.start()
	_turn_key = ""
	pending.clear()          # the opening view already carries the first roll / hand
	state = "playing"
	games += 1


func _on_event(ev: Dictionary) -> void:
	# Moves are logged before they are announced, so the fog at this moment
	# decides who may not see them.
	while hidden_for.size() < gm.move_log.size():
		var mover := int(gm.move_log[hidden_for.size()].seat)
		var opp := 1 - mover
		hidden_for.append(opp if Protocol.fogged(gm, opp) else -1)
	var hid := -1
	if str(ev.get("type", "")) in ["moved", "mirror_moved"] and not hidden_for.is_empty():
		hid = hidden_for.back()
	pending.append({"ev": ev, "hidden": hid})
	if gm.over:
		state = "over"


## The pending events as `seat` may see them.
func events_for(seat: int) -> Array:
	var out: Array = []
	for p in pending:
		var e := Protocol.filter_event(p.ev, seat, int(p.hidden))
		if not e.is_empty():
			out.append(e)
	return out


func view_for(seat: int) -> Dictionary:
	return Protocol.view_for(gm, seat, hidden_for)


## Clocks run once both have moved; until then a stalled game is aborted.
func tick(delta: int, now_ms: int, first_move_ms: int) -> void:
	if Protocol.clocks_running(gm):
		gm.tick(delta)
		return
	var key := "%d/%d" % [gm.turn_seat, gm.move_log.size()]
	if key != _turn_key:
		_turn_key = key
		first_move_by = now_ms + first_move_ms
	elif now_ms > first_move_by:
		gm.end_game(-1, "aborted")


## Swap seats for a rematch, so colours alternate.
func swap_seats() -> void:
	guests = [guests[1], guests[0]]
	names = [names[1], names[0]]
	away_until = [away_until[1], away_until[0]]
