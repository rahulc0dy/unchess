extends Control
## New game: mode, clock, opponent and colour, then start.

const MODE_BLURB := {
	"standard": "Classic chess rules.",
	"dice": "Two dice decide which piece moves, and how many times.",
	"uno": "Play one card a turn to bend the rules: skips, freezes, extra moves.",
}
const OPPONENTS := [
	["Easy computer", "ai", 1], ["Medium computer", "ai", 2], ["Hard computer", "ai", 3], ["Friend on this phone", "human", 0],
	["Friend online", "online", 0],
]
const OPPONENT_SUB := {
	"human": "Pass the phone between turns. Unrated.",
	"online": "Send your friend a code to join. Unrated.",
}
const OPPONENT_ICON := {"ai": "bot", "human": "users", "online": "swords"}

var mode := "standard"
var tc := "blitz_5_0"
var opponent := 0
var color := "white"


func _ready() -> void:
	if Services.setup_mode != "" and Services.backend.is_mode_unlocked(Services.setup_mode):
		mode = Services.setup_mode
	Services.setup_mode = ""
	if Services.setup_online:
		opponent = OPPONENTS.size() - 1
		Services.setup_online = false
	var last: MatchConfig = Services.last_config
	if last:
		tc = last.time_control
	_build()


func on_back() -> void:
	Services.goto("menu")


func _build() -> void:
	var keep := 0
	if has_meta("scroll") and is_instance_valid(get_meta("scroll")):
		keep = (get_meta("scroll") as ScrollContainer).scroll_vertical
	for c in get_children():
		c.queue_free()
	_restore_scroll.call_deferred(keep)
	var content := UiKit.screen(self, "New game", {"back": func(): Services.goto("menu")})

	var modes: Array = []
	for m in ["standard", "dice", "uno"]:
		var unlocked: bool = Services.backend.is_mode_unlocked(m)
		modes.append([m, {"standard": "Standard", "dice": "Dice", "uno": "Uno"}[m], unlocked])
	content.add_child(UiKit.segmented(modes, mode, func(m): mode = m; _build()))
	var blurb: String = MODE_BLURB[mode]
	var locked: Array = []
	for m in ["uno", "dice"]:
		if not Services.backend.is_mode_unlocked(m):
			locked.append("%s unlocks at level %d" % [UiKit.mode_name(m), Economy.mode_unlock_level(m)])
	if not locked.is_empty():
		blurb += " " + ". ".join(locked) + "."
	content.add_child(UiKit.label(blurb, UiKit.SMALL, UiKit.MUTED, "text", true))

	content.add_child(UiKit.section("Clock"))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	content.add_child(grid)
	for id in TimeControls.ORDER:
		var info: Dictionary = TimeControls.ALL[id]
		var parts: PackedStringArray = str(info.label).split(" ")
		if not TimeControls.is_timed(id):
			parts = PackedStringArray(["Relaxed", "No clock"])
		var v := UiKit.vbox(0)
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		var n := UiKit.label(parts[1], UiKit.TITLE if TimeControls.is_timed(id) else UiKit.BODY, UiKit.INK, "num")
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(n)
		var cat := UiKit.label(parts[0], UiKit.CAPTION, UiKit.MUTED)
		cat.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(cat)
		var b := UiKit.tile(v, func(): tc = id; _build(), id == tc, Vector2(0, 58))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(b)
	var reward: Dictionary = Economy.REWARDS[TimeControls.ALL[tc].category]
	var rh := UiKit.hbox(6)
	rh.add_child(UiKit.label("A win pays", UiKit.SMALL, UiKit.MUTED))
	rh.add_child(UiKit.amount("coin", int(reward.coins), UiKit.SMALL))
	rh.add_child(UiKit.label("and %d XP. A loss pays 30%%." % int(reward.xp), UiKit.SMALL, UiKit.MUTED))
	content.add_child(rh)

	content.add_child(UiKit.section("Opponent"))
	var rows: Array = []
	for i in OPPONENTS.size():
		var o: Array = OPPONENTS[i]
		var sub: String = "Rating %d" % Elo.AI_RATING[o[2]] if o[1] == "ai" else OPPONENT_SUB[o[1]]
		var lead := UiKit.icon(OPPONENT_ICON[o[1]], 24, UiKit.FELT if i == opponent else UiKit.MUTED)
		var trail := _radio(i == opponent)
		rows.append(UiKit.row(lead, o[0], sub, trail, func(): opponent = i; _build()))
	content.add_child(UiKit.group(rows))

	if OPPONENTS[opponent][1] in ["ai", "online"]:
		content.add_child(UiKit.section("Play as"))
		content.add_child(UiKit.segmented([["white", "White"], ["random", "Random"], ["black", "Black"]], color, func(c): color = c; _build()))

	# pinned start button
	var root: VBoxContainer = get_meta("root")
	var foot := UiKit.margin(16, 8, 16, 12)
	root.add_child(foot)
	root.move_child(foot, root.get_child_count() - 2)
	var online: bool = OPPONENTS[opponent][1] == "online"
	var start := UiKit.button("Get a code to share" if online else "Start game", _start, "primary", "swords" if online else "play")
	start.custom_minimum_size.y = 54
	start.add_theme_font_size_override("font_size", UiKit.TITLE)
	foot.add_child(start)


func _restore_scroll(v: int) -> void:
	await get_tree().process_frame
	if has_meta("scroll") and is_instance_valid(get_meta("scroll")):
		(get_meta("scroll") as ScrollContainer).scroll_vertical = v


func _radio(on: bool) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(22, 22)
	p.add_theme_stylebox_override("panel", UiKit.box(UiKit.FELT if on else UiKit.SURFACE, 99, UiKit.FELT if on else UiKit.FAINT, 2, 0, 0))
	if on:
		var c := UiKit.icon("check", 14, UiKit.SURFACE)
		c.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		p.add_child(c)
	return p


func _start() -> void:
	if OPPONENTS[opponent][1] == "online":
		Online.create_request = {"mode": mode, "tc": tc, "color": color}
		if Online.is_online():
			Online.create(mode, tc, color)
		Services.goto("online")
		return
	var cfg := MatchConfig.new()
	cfg.mode = mode
	cfg.time_control = tc
	cfg.seed = randi()
	var o: Array = OPPONENTS[opponent]
	var me_white := color == "white" or (color == "random" and randi() % 2 == 0)
	var profile: Dictionary = Services.backend.profile()
	var me := {"kind": "human", "name": profile.user.username, "difficulty": 0}
	var them := {"kind": o[1], "name": "%s computer" % ["Easy", "Medium", "Hard"][maxi(0, int(o[2]) - 1)] if o[1] == "ai" else "Player 2", "difficulty": o[2]}
	if o[1] == "human":
		me.name = "Player 1"
		me_white = true
	cfg.players = [me, them] if me_white else [them, me]
	cfg.rated = o[1] == "ai"
	Services.pending_config = cfg
	Services.goto("game")
