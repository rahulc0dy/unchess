class_name MatchConfig
extends RefCounted
## Everything needed to create (or, online, re-create on a server) a match.

var mode := "standard"           # standard | dice | uno
var time_control := "blitz_5_0"
var seed := 1
## Per seat (0 = White at start): {kind: "human"|"ai", name, difficulty 1..3}
var players: Array = [
	{"kind": "human", "name": "You", "difficulty": 1},
	{"kind": "ai", "name": "Computer", "difficulty": 1},
]
var rated := true
var start_fen := ""


func to_dict() -> Dictionary:
	return {"mode": mode, "time_control": time_control, "seed": seed, "players": players.duplicate(true), "rated": rated, "start_fen": start_fen}


static func from_dict(d: Dictionary) -> MatchConfig:
	var c := MatchConfig.new()
	c.mode = d.get("mode", "standard")
	c.time_control = d.get("time_control", "blitz_5_0")
	c.seed = int(d.get("seed", 1))
	c.players = d.get("players", c.players).duplicate(true)
	c.rated = d.get("rated", true)
	c.start_fen = d.get("start_fen", "")
	return c


func human_seats() -> Array[int]:
	var out: Array[int] = []
	for i in players.size():
		if players[i].kind == "human":
			out.append(i)
	return out
