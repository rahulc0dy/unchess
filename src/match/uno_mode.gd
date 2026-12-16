class_name UnoMode
extends ModeHandler
## Uno Chess: a hand of cards, one card per turn, played before your move.

const START_HAND := 5
const MAX_HAND := 7

var hands: Array = [[], []]
var deck: Array[int] = []
var discard_pile: Array[int] = []
var shield: Array[bool] = [false, false]
var freeze: Array = [{"type": 0, "turns": 0}, {"type": 0, "turns": 0}]   # applies to that seat's turns
var reverse_turns := 0
var extra_moves: Array[int] = [0, 0]   # moves for that seat's next turn
var skip_by := -1                      # seat whose opponent loses the next turn
var fog_on: Array[bool] = [false, false]   # seat whose view is fogged on its turn
var mirror_by := -1
var card_played := false
var storm := false
var moves_left := 1
var needs_discard := -1
var turn_card: Array[int] = [-1, -1]   # card played on each seat's latest turn


func setup(gm) -> void:
	deck = Cards.build_deck(gm.rng, _left_out(gm))
	for i in START_HAND:
		for seat in 2:
			_draw(gm, seat, false)


## Cards that do nothing in this game (Time Steal without a clock).
func _left_out(gm) -> Array:
	return [] if gm.timed else [Cards.TIME_STEAL]


func _draw(gm, seat: int, announce := true) -> void:
	if deck.is_empty():
		deck = discard_pile.duplicate()
		discard_pile.clear()
		gm.rng.shuffle(deck)
		if deck.is_empty():
			deck = Cards.build_deck(gm.rng, _left_out(gm))
	var card: int = deck.pop_back()
	hands[seat].append(card)
	var s: Dictionary = gm.stats.seats[seat]
	s.max_hand = maxi(s.max_hand, hands[seat].size())
	if announce:
		gm.emit_event({"type": "card_drawn", "seat": seat, "card": card})


func swapped() -> bool:
	return reverse_turns > 0


func on_turn_start(gm) -> void:
	var seat: int = gm.turn_seat
	card_played = false
	storm = false
	turn_card[seat] = -1
	moves_left = extra_moves[seat] if extra_moves[seat] > 0 else 1
	extra_moves[seat] = 0
	if fog_on[seat]:
		gm.emit_event({"type": "fog_changed", "seat": seat, "on": true})


func move_options(gm) -> Dictionary:
	var seat: int = gm.turn_seat
	var opts := {}
	if storm:
		opts["pawn_storm"] = true
	if freeze[seat].turns > 0:
		var frozen := opts.duplicate()
		frozen["frozen"] = [freeze[seat].type]
		# a freeze never creates a stalemate: ignore it if it leaves no move
		if not gm.board.legal_moves(frozen).is_empty():
			return frozen
	return opts


func after_move(gm, m: int) -> bool:
	moves_left -= 1
	if mirror_by == 1 - gm.turn_seat:
		_mirror(gm, m)
	return moves_left > 0


func _mirror(gm, m: int) -> void:
	var seat := mirror_by
	mirror_by = -1
	var b: Board = gm.board
	var to := Move.to_sq(m)
	var ty := Piece.PAWN if Move.promo(m) != 0 else Piece.type_of(b.squares[to])
	var mf := Move.from_sq(m) ^ 56
	var mt := to ^ 56
	# board.side is now the mirror player's colour
	var piece := b.squares[mf]
	if piece == 0 or Piece.type_of(piece) != ty or Piece.color_of(piece) != b.side:
		gm.emit_event({"type": "mirror_fizzled", "seat": seat})
		return
	for mm in b.legal_moves():
		if Move.from_sq(mm) != mf or Move.to_sq(mm) != mt:
			continue
		if Move.promo(mm) != 0 and Move.promo(mm) != Piece.QUEEN:
			continue
		b.make_move(mm)
		var checks := b.in_check(b.side)
		b.undo_move()
		if checks:
			break
		var captured := b.captured_by(mm)
		var san := b.san(mm)
		b.make_move(mm)
		gm.stats.on_move(seat, mm, piece, captured)
		gm.move_log.append({"seat": seat, "uci": Move.to_uci(mm), "san": san + " (mirror)"})
		gm.emit_event({"type": "mirror_moved", "seat": seat, "uci": Move.to_uci(mm), "san": san, "capture": captured, "piece": piece})
		return
	gm.emit_event({"type": "mirror_fizzled", "seat": seat})


func on_turn_end(gm) -> bool:
	var seat: int = gm.turn_seat
	if freeze[seat].turns > 0:
		freeze[seat].turns -= 1
	if fog_on[seat]:
		fog_on[seat] = false
		gm.emit_event({"type": "fog_changed", "seat": seat, "on": false})
	if reverse_turns > 0:
		reverse_turns -= 1
		if reverse_turns == 0:
			gm.emit_event({"type": "reverse_ended"})
	if hands[seat].size() >= MAX_HAND:
		needs_discard = seat
		gm.emit_event({"type": "discard_required", "seat": seat})
		return false
	_draw(gm, seat)
	return true


func next_seat(gm, seat: int) -> int:
	var opp := 1 - seat
	if skip_by == seat:
		skip_by = -1
		if not gm.board.in_check(gm.color_for_seat(opp)):
			gm.emit_event({"type": "turn_skipped", "seat": opp, "reason": "skip_card"})
			return seat
	return opp


func awaiting(_gm) -> String:
	return "discard" if needs_discard >= 0 else ""


func ai_depth_penalty(_gm, seat: int) -> int:
	return 1 if fog_on[seat] else 0


func handle_command(gm, seat: int, cmd: Dictionary) -> Dictionary:
	match cmd.get("type", ""):
		"discard":
			if needs_discard != seat:
				return _err("no_discard_needed")
			var i: int = int(cmd.get("index", -1))
			if i < 0 or i >= hands[seat].size():
				return _err("bad_index")
			discard_pile.append(hands[seat].pop_at(i))
			needs_discard = -1
			_draw(gm, seat)
			gm.pass_turn()
			return _ok()
		"play_card":
			return _play(gm, seat, cmd)
	return _err("unknown_command")


func _play(gm, seat: int, cmd: Dictionary) -> Dictionary:
	if gm.awaiting() != "move":
		return _err("not_awaiting_move")
	if card_played:
		return _err("card_already_played")
	if gm.turn_moves > 0:
		return _err("card_after_move")
	var i: int = int(cmd.get("index", -1))
	if i < 0 or i >= hands[seat].size():
		return _err("bad_index")
	var card: int = hands[seat][i]
	var opp := 1 - seat
	var my_color: int = gm.color_for_seat(seat)
	var promo_sq := -1
	var promo_type := 0
	# validate arguments before consuming the card
	match card:
		Cards.FREEZE:
			var pt := int(cmd.get("piece_type", 0))
			if pt < Piece.PAWN or pt > Piece.QUEEN:
				return _err("bad_piece_type")
		Cards.WILD_PROMOTE:
			promo_sq = Move.sq_from_name(str(cmd.get("square", "")))
			promo_type = Piece.letter_to_type(str(cmd.get("promo", "q")))
			if promo_sq < 0 or gm.board.squares[promo_sq] != Piece.make(Piece.PAWN, my_color):
				return _err("bad_square")
			if promo_type < Piece.KNIGHT or promo_type > Piece.QUEEN:
				return _err("bad_promo")
			if gm.board.in_check(my_color):
				return _err("in_check")
		Cards.REVERSE:
			# the swap must leave the side to move with a legal move
			if reverse_turns == 0 and not shield[opp] and not gm._color_can_move(1 - my_color):
				return _err("reverse_not_possible")
	hands[seat].remove_at(i)
	discard_pile.append(card)
	card_played = true
	turn_card[seat] = card
	var s: Dictionary = gm.stats.seats[seat]
	s.cards_played += 1
	s.card_types[str(card)] = s.card_types.get(str(card), 0) + 1
	gm.emit_event({"type": "card_played", "seat": seat, "card": card})
	if card in Cards.HOSTILE and shield[opp]:
		shield[opp] = false
		gm.emit_event({"type": "card_blocked", "seat": opp, "card": card})
		return _ok()
	match card:
		Cards.SKIP:
			skip_by = seat
		Cards.REVERSE:
			reverse_turns = 6   # 3 turns for each player, starting with this one
			gm.board.set_side(gm.color_for_seat(seat))
		Cards.PLUS2, Cards.PLUS4:
			var n := 2 if card == Cards.PLUS2 else 4
			if Cards.PLUS_TARGETS_OPPONENT:
				extra_moves[opp] = n
			else:
				moves_left = n
		Cards.SHIELD:
			shield[seat] = true
		Cards.FREEZE:
			freeze[opp] = {"type": int(cmd.piece_type), "turns": 2}
		Cards.PAWN_STORM:
			storm = true
		Cards.TIME_STEAL:
			var amt := mini(30000, maxi(0, gm.clock_ms[opp] - 1000))
			gm.clock_ms[opp] -= amt
			gm.clock_ms[seat] += amt
			gm.emit_event({"type": "clock_changed", "seat": seat, "amount": amt})
		Cards.FOG:
			fog_on[opp] = true
		Cards.MIRROR:
			mirror_by = seat
		Cards.WILD_PROMOTE:
			gm.board.set_piece(promo_sq, Piece.make(promo_type, my_color))
			s.promotions += 1
			if promo_type == Piece.QUEEN:
				s.promoted_queen += 1
			gm.record_special_move("%s=%s (Wild)" % [Move.sq_name(promo_sq), Piece.LETTERS[promo_type].to_upper()], promo_sq)
	return _ok()


func on_game_over(gm) -> void:
	var w: int = gm.result.winner_seat
	if gm.result.reason == "checkmate" and w >= 0 and w == gm.last_mover_seat:
		gm.stats.seats[w].final_card = turn_card[w]


func snapshot() -> Dictionary:
	return {
		"hands": hands.duplicate(true), "deck_size": deck.size(), "shield": shield.duplicate(),
		"freeze": freeze.duplicate(true), "reverse_turns": reverse_turns, "fog_on": fog_on.duplicate(),
		"mirror_by": mirror_by, "card_played": card_played, "moves_left": moves_left, "needs_discard": needs_discard,
	}


func _ok() -> Dictionary:
	return {"ok": true, "error": ""}


func _err(e: String) -> Dictionary:
	return {"ok": false, "error": e}
