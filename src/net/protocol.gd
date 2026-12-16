class_name Protocol
extends RefCounted
## The online wire format, shared by the game server and the app, and the rules
## for what each player may see. Everything here is pure (no sockets, no nodes),
## so it can be tested directly.
##
## Messages are JSON objects with a "t" (type) field. Client to server:
##   hello {v, token?, name}         first message; token proves a returning guest
##   create {mode, tc, color}        open a room; reply "created" {code}
##   join {code}                     join a friend's room; both get "start"
##   cancel                          close your waiting room
##   cmd {cmd}                       a game command (see sanitize_command)
##   rematch                         after the game; both must ask
##   leave                           resign (if playing) and leave the room
## Server to client:
##   welcome {token?, id}            token only when a new guest was created
##   created {code, expires_in}
##   start {seat, players, mode, tc, rated, view, resumed}
##   update {view, events}
##   rejected {error}                a command the rules refused
##   presence {online}               the opponent dropped or came back
##   rematch_offered, closed {reason}, error {code}

const VERSION := 1
const MAX_MESSAGE_BYTES := 2048          # client -> server
const MAX_SERVER_MESSAGE_BYTES := 262144 # server -> client (long games carry long move lists)
const MAX_DEPTH := 4                     # JSON nesting allowed in a client message
const MAX_SERVER_DEPTH := 8               # views nest a little deeper
const CODE_ALPHABET := "ABCDEFGHJKMNPQRSTUVWXYZ23456789"   # no 0/O, 1/I/L
const CODE_LENGTH := 6
const NAME_MAX := 20
const MODES := ["standard", "dice", "uno"]
const COLORS := ["white", "black", "random"]
const SIMPLE_COMMANDS := ["resign", "offer_draw", "accept_draw", "decline_draw"]
const MAX_CARD_INDEX := 15

static var _uci_re: RegEx
static var _sq_re: RegEx
static var _hex_re: RegEx


static func _static_init() -> void:
	_uci_re = RegEx.create_from_string("^[a-h][1-8][a-h][1-8][qrbn]?$")
	_sq_re = RegEx.create_from_string("^[a-h][1-8]$")
	_hex_re = RegEx.create_from_string("^[0-9a-f]{64}$")


## True in the dedicated server (its export, or the server scene run from the
## project): the app's autoloads then stay out of the way.
static func running_as_server() -> bool:
	return OS.has_feature("dedicated_server") or "res://server/server_main.tscn" in OS.get_cmdline_args()


# ---------------------------------------------------------------- framing

static func encode(t: String, fields := {}) -> String:
	var d := fields.duplicate()
	d["t"] = t
	return JSON.stringify(d)


## A message object, or {} for anything malformed. Never raises an engine error.
static func parse(text: String, max_bytes := MAX_MESSAGE_BYTES, max_depth := MAX_DEPTH) -> Dictionary:
	if text.length() > max_bytes or text.to_utf8_buffer().size() > max_bytes:
		return {}
	if _depth(text, max_depth) > max_depth:
		return {}
	var j := JSON.new()
	if j.parse(text) != OK:
		return {}
	var d = j.data
	if not (d is Dictionary) or not (d.get("t") is String):
		return {}
	return d


## Bracket nesting outside strings, checked before handing text to the parser.
static func _depth(text: String, give_up_after: int) -> int:
	var depth := 0
	var worst := 0
	var in_str := false
	var esc := false
	for ch in text:
		if in_str:
			if esc:
				esc = false
			elif ch == "\\":
				esc = true
			elif ch == "\"":
				in_str = false
		elif ch == "\"":
			in_str = true
		elif ch == "{" or ch == "[":
			depth += 1
			worst = maxi(worst, depth)
			if worst > give_up_after:
				return worst
		elif ch == "}" or ch == "]":
			depth -= 1
	return worst


# ---------------------------------------------------------------- input checks

## A whole number within [lo, hi] (JSON numbers arrive as floats), else -1.
static func _int_in(v, lo: int, hi: int) -> int:
	if not (v is int or v is float):
		return -1
	var f := float(v)
	if is_nan(f) or f != floorf(f) or f < lo or f > hi:
		return -1
	return int(f)


## Only known commands with well-formed fields survive; extra fields are dropped.
## Returns {} for anything else. The seat is never taken from the message.
static func sanitize_command(d) -> Dictionary:
	if not (d is Dictionary):
		return {}
	var t = d.get("type")
	if not (t is String):
		return {}
	if t in SIMPLE_COMMANDS:
		return {"type": t}
	match t:
		"move":
			var uci = d.get("uci")
			if uci is String and _uci_re.search(uci):
				return {"type": "move", "uci": uci}
		"discard":
			var i := _int_in(d.get("index"), 0, MAX_CARD_INDEX)
			if i >= 0:
				return {"type": "discard", "index": i}
		"play_card":
			var i := _int_in(d.get("index"), 0, MAX_CARD_INDEX)
			if i < 0:
				return {}
			var out := {"type": "play_card", "index": i}
			if d.has("piece_type"):
				var pt := _int_in(d.piece_type, Piece.PAWN, Piece.KING)
				if pt < 0:
					return {}
				out.piece_type = pt
			if d.has("square"):
				var sq = d.square
				if not (sq is String and _sq_re.search(sq)):
					return {}
				out.square = sq
			if d.has("promo"):
				var pr = d.promo
				if not (pr is String and pr in ["q", "r", "b", "n"]):
					return {}
				out.promo = pr
			return out
	return {}


## Printable, single-spaced, at most NAME_MAX characters; "Guest" otherwise.
static func sanitize_name(s) -> String:
	if not (s is String):
		return "Guest"
	var out := ""
	var last_space := true
	for ch in (s as String):
		var c := ch.unicode_at(0)
		if c < 32 or (c >= 127 and c < 160) or (c >= 0x200B and c <= 0x200F) \
				or (c >= 0x202A and c <= 0x202E) or (c >= 0x2060 and c <= 0x2069) or c == 0xFEFF or c == 0xFFFD:
			continue
		var space := ch == " " or c == 0x3000 or c == 0xA0
		if space:
			if last_space:
				continue
			ch = " "
		last_space = space
		out += ch
		if out.length() >= NAME_MAX:
			break
	out = out.strip_edges()
	return out if out != "" else "Guest"


static func normalize_code(s) -> String:
	return (s as String).strip_edges().to_upper() if s is String else ""


static func valid_code(s) -> bool:
	if not (s is String) or (s as String).length() != CODE_LENGTH:
		return false
	for ch in (s as String):
		if not CODE_ALPHABET.contains(ch):
			return false
	return true


## A room code from the system's secure random source, without modulo bias.
static func new_code() -> String:
	var crypto := Crypto.new()
	var n := CODE_ALPHABET.length()
	var limit := 256 - (256 % n)
	var out := ""
	while out.length() < CODE_LENGTH:
		for b in crypto.generate_random_bytes(16):
			if b < limit:
				out += CODE_ALPHABET[b % n]
				if out.length() == CODE_LENGTH:
					break
	return out


## 256 random bits as 64 hex characters.
static func new_token() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()


static func valid_token(s) -> bool:
	return s is String and _hex_re.search(s) != null


static func hash_token(token: String) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(token.to_utf8_buffer())
	return h.finish().hex_encode()


## Release builds talk only over TLS. Debug builds may also use plain ws:// to
## this machine or a private network address (a dev server on the LAN).
static func url_allowed(url: String, debug: bool) -> bool:
	if url.begins_with("wss://"):
		return url.length() > 6
	if not (debug and url.begins_with("ws://")):
		return false
	var host := url.substr(5)
	for sep in ["/", "?", "#"]:
		var i := host.find(sep)
		if i >= 0:
			host = host.substr(0, i)
	if host.begins_with("["):
		return host.begins_with("[::1]")
	var colon := host.rfind(":")
	if colon >= 0:
		host = host.substr(0, colon)
	if host == "localhost":
		return true
	if not host.is_valid_ip_address():
		return false
	var p := host.split(".")
	if p.size() != 4:
		return false
	var a := int(p[0])
	var b := int(p[1])
	return a == 127 or a == 10 or (a == 192 and b == 168) or (a == 172 and b >= 16 and b <= 31)


## A server "start" message the app can build a game screen from.
static func valid_start(m: Dictionary) -> bool:
	var seat = m.get("seat")
	var names = m.get("names")
	return (seat is int or seat is float) and (int(seat) == 0 or int(seat) == 1) \
		and names is Array and names.size() == 2 \
		and m.get("mode") is String and m.mode in MODES \
		and m.get("tc") is String and TimeControls.ALL.has(m.tc) \
		and m.get("view") is Dictionary


# ---------------------------------------------------------------- views

## Online clocks start once both players have made a move (as on chess.com),
## so a game can begin while its creator is still sharing the code.
static func clocks_running(gm: GameMatch) -> bool:
	var seen := [false, false]
	for e in gm.move_log:
		seen[int(e.seat)] = true
	return seen[0] and seen[1]


## True while `seat` is under Fog of War (the opponent's pieces are hidden from it).
static func fogged(gm: GameMatch, seat: int) -> bool:
	return gm.mode is UnoMode and (gm.mode as UnoMode).fog_on[seat] and not gm.over


## What `seat` may know about the game right now. `hidden_for[i]` is the seat
## from which move i is hidden while that seat stays fogged (or -1).
## Never contains the seed, the deck order or the opponent's hand.
static func view_for(gm: GameMatch, seat: int, hidden_for: Array) -> Dictionary:
	var fog := fogged(gm, seat)
	var b := gm.board
	var fen := b.to_fen()
	if fog:
		var opp_color := gm.color_for_seat(1 - seat)
		var c := b.clone()
		for sq in 64:
			if c.squares[sq] != 0 and Piece.color_of(c.squares[sq]) == opp_color:
				c.squares[sq] = 0
		fen = c.to_fen()
	var moves: Array = []
	for i in gm.move_log.size():
		var e: Dictionary = gm.move_log[i]
		var hide: bool = fog and i < hidden_for.size() and int(hidden_for[i]) == seat
		moves.append({"seat": int(e.seat), "san": "?" if hide else str(e.san), "uci": "" if hide else str(e.uci)})
	var last := ""
	if not moves.is_empty():
		last = moves.back().uci
	var my_turn := gm.current_seat() == seat and gm.awaiting() == "move"
	var legal: Array = []
	if my_turn:
		for m in gm.legal_moves():
			legal.append(Move.to_uci(m))
	var side_is_mine := gm.color_for_seat(seat) == b.side
	return {
		"seat": seat,
		"fen": fen,
		"last": last,
		"moves": moves,
		"legal": legal,
		"turn_seat": gm.turn_seat,
		"turn_moves": gm.turn_moves,
		"turn_number": gm.turn_number,
		"awaiting": gm.awaiting(),
		"started": gm.started,
		"over": gm.over,
		"result": {"winner_seat": int(gm.result.winner_seat), "reason": str(gm.result.reason)},
		"clock_ms": [gm.clock_ms[0], gm.clock_ms[1]],
		"timed": gm.timed,
		"clock_running": clocks_running(gm),
		"draw_offer": gm.draw_offer,
		"in_check": b.in_check(b.side) if (side_is_mine or not fog) else false,
		"captured": [gm.stats.seats[0].captured_types.duplicate(), gm.stats.seats[1].captured_types.duplicate()],
		"mode": _mode_view(gm, seat),
	}


static func _mode_view(gm: GameMatch, seat: int) -> Dictionary:
	if gm.mode is UnoMode:
		var u: UnoMode = gm.mode
		return {
			"kind": "uno",
			"hand": Array(u.hands[seat]).duplicate(),
			"hand_counts": [u.hands[0].size(), u.hands[1].size()],
			"deck_size": u.deck.size(),
			"shield": [u.shield[0], u.shield[1]],
			"freeze": u.freeze.duplicate(true),
			"reverse_turns": u.reverse_turns,
			"fog_on": [u.fog_on[0], u.fog_on[1]],
			"mirror_by": u.mirror_by,
			"card_played": u.card_played,
			"moves_left": u.moves_left,
			"needs_discard": u.needs_discard,
			"extra_moves": [u.extra_moves[0], u.extra_moves[1]],
			"storm": u.storm,
		}
	if gm.mode is DiceMode:
		var d: DiceMode = gm.mode
		return {
			"kind": "dice", "die1": d.die1, "die2": d.die2, "moves_left": d.moves_left,
			"piece_type": d.piece_type, "free": d.free, "in_check": d.in_check, "rerolled": d.rerolled,
		}
	return {"kind": "standard"}


## The event as `seat` may see it, or {} to drop it. `hidden_for` is the seat
## that a move event must be hidden from (it was made under that seat's fog).
static func filter_event(ev: Dictionary, seat: int, hidden_for: int) -> Dictionary:
	var e := ev.duplicate(true)
	match str(e.get("type", "")):
		"card_drawn":
			if int(e.get("seat", -1)) != seat:
				e.erase("card")
		"moved", "mirror_moved":
			if hidden_for == seat and int(e.get("seat", -1)) != seat:
				e.uci = ""
				e.san = "?"
				e.capture = 0
				e.piece = 0
	return e


# ---------------------------------------------------------------- account tickets
# The accounts service (api/internal/ticket) signs a short-lived ticket:
#   base64url(payload) "." base64url(HMAC-SHA256(secret, base64url(payload)))
# with payload {"uid":"<digits>","name":"<username>","exp":<unix seconds>}.

const TICKET_MAX := 512
static var _b64url_re := RegEx.create_from_string("^[A-Za-z0-9_-]+$")
static var _uid_re := RegEx.create_from_string("^[0-9]{1,19}$")
static var _username_re := RegEx.create_from_string("^[A-Za-z0-9_]{3,20}$")


## Returns {uid, name} for a genuine, unexpired ticket; {} for anything else.
static func verify_ticket(ticket, secret: PackedByteArray, now_s: int) -> Dictionary:
	if not (ticket is String) or (ticket as String).length() > TICKET_MAX or secret.size() != 32:
		return {}
	var parts := (ticket as String).split(".")
	if parts.size() != 2 or parts[0].is_empty() or parts[1].is_empty():
		return {}
	var sig := _b64url_decode(parts[1])
	var crypto := Crypto.new()
	var want := crypto.hmac_digest(HashingContext.HASH_SHA256, secret, parts[0].to_utf8_buffer())
	if sig.size() != want.size() or not crypto.constant_time_compare(sig, want):
		return {}
	var raw := _b64url_decode(parts[0])
	var j := JSON.new()
	if raw.is_empty() or j.parse(raw.get_string_from_utf8()) != OK or not (j.data is Dictionary):
		return {}
	var d: Dictionary = j.data
	var uid = d.get("uid")
	var name = d.get("name")
	var exp = d.get("exp")
	if not (uid is String) or _uid_re.search(uid) == null:
		return {}
	if not (name is String) or _username_re.search(name) == null:
		return {}
	if not (exp is float or exp is int) or now_s >= int(exp):
		return {}
	return {"uid": uid, "name": name}


static func _b64url_decode(s: String) -> PackedByteArray:
	if s.is_empty() or s.length() % 4 == 1 or _b64url_re.search(s) == null:
		return PackedByteArray()
	var std := s.replace("-", "+").replace("_", "/")
	while std.length() % 4 != 0:
		std += "="
	return Marshalls.base64_to_raw(std)
