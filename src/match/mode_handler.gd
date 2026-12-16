class_name ModeHandler
extends RefCounted
## Hooks a game mode implements. GameMatch calls these; defaults = standard chess.


func setup(_gm) -> void:
	pass


## Turn begins for gm.turn_seat (after game-end checks). May call gm.skip_turn().
func on_turn_start(_gm) -> void:
	pass


## Options for Board.legal_moves (pawn_storm, frozen).
func move_options(_gm) -> Dictionary:
	return {}


func filter_moves(_gm, moves: Array[int]) -> Array[int]:
	return moves


## After a chess move of the current turn. True = same seat moves again
## (GameMatch still ends the sequence if the move gave check).
func after_move(_gm, _m: int) -> bool:
	return false


## Turn is over. Return false to hold the turn (e.g. a discard is required);
## the mode then calls gm.pass_turn() itself.
func on_turn_end(_gm) -> bool:
	return true


func next_seat(_gm, seat: int) -> int:
	return 1 - seat


## "" = default ("move"), or a mode-specific wait such as "discard".
func awaiting(_gm) -> String:
	return ""


## True while each seat controls the other colour (Uno Reverse).
func swapped() -> bool:
	return false


## Extra think-depth penalty for the AI on this turn (Uno Fog).
func ai_depth_penalty(_gm, _seat: int) -> int:
	return 0


func handle_command(_gm, _seat: int, _cmd: Dictionary) -> Dictionary:
	return {"ok": false, "error": "unknown_command"}


## Called once when the game ends (gm.result is set).
func on_game_over(_gm) -> void:
	pass


func snapshot() -> Dictionary:
	return {}
