extends Control
## Daily and weekly quests (with rerolls) and the four story quest chains.


func _ready() -> void:
	var content := UiKit.screen(self, "Quests", {"tab": "quests", "wallet": true})
	var q: Dictionary = Services.backend.quests()

	content.add_child(UiKit.section("Daily", "Resets at midnight"))
	var rows: Array = []
	for i in q.daily.size():
		rows.append(_quest_row(q.daily[i], i, Economy.DAILY_QUEST_XP, int(q.reroll_cost)))
	content.add_child(UiKit.group(rows))
	var reroll_note := "Swap a daily quest for free once a day." if int(q.rerolls_left) > 0 else "Swapping another daily quest costs %d coins." % int(q.reroll_cost)
	var note := UiKit.label(reroll_note, UiKit.SMALL, UiKit.MUTED, "text", true)
	content.add_child(note)

	content.add_child(UiKit.section("Weekly", "Resets on Monday"))
	rows = []
	for quest in q.weekly:
		rows.append(_quest_row(quest, -1, Economy.WEEKLY_QUEST_XP, 0))
	content.add_child(UiKit.group(rows))

	content.add_child(UiKit.section("Story"))
	for c in q.chains:
		content.add_child(_chain(c))


func _quest_row(quest: Dictionary, slot: int, xp: int, reroll_cost: int) -> Control:
	var done: bool = quest.done
	var m := UiKit.margin(16, 12, 10, 12)
	var h := UiKit.hbox(12)
	m.add_child(h)
	h.add_child(UiKit.icon("badge-check" if done else "target", 24, UiKit.FELT if done else UiKit.MUTED))
	var v := UiKit.vbox(6)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	v.add_child(UiKit.label(str(quest.text), UiKit.BODY, UiKit.INK, "medium", true))
	var ph := UiKit.hbox(8)
	v.add_child(ph)
	var bar := UiKit.progress(int(quest.progress), int(quest.target), UiKit.FELT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ph.add_child(bar)
	ph.add_child(UiKit.label("%d/%d" % [mini(int(quest.progress), int(quest.target)), int(quest.target)], UiKit.CAPTION, UiKit.MUTED, "num"))
	var rv := UiKit.vbox(2)
	rv.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(rv)
	var coins := UiKit.amount("coin", int(quest.coins), UiKit.BODY, "+")
	coins.alignment = BoxContainer.ALIGNMENT_END
	rv.add_child(coins)
	var xl := UiKit.label("+%d XP" % xp, UiKit.CAPTION, UiKit.FELT, "num")
	xl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rv.add_child(xl)
	if slot >= 0 and not done:
		var tip := "Swap this quest" if reroll_cost == 0 else "Swap this quest for %d coins" % reroll_cost
		h.add_child(UiKit.icon_button("refresh-cw", func(): _reroll(slot, reroll_cost), tip, UiKit.MUTED))
	return m


func _chain(c: Dictionary) -> Control:
	var unlocked: bool = c.unlocked
	var step := int(c.step)
	var rows: Array = []
	var status := "Complete" if c.done else ("Step %d of %d" % [step + 1, c.steps.size()] if unlocked else "Unlocks at level %d" % int(c.unlock_level))
	var head := UiKit.row(null, str(c.name), str(c.blurb), null, Callable(), "bold")
	var head_text: VBoxContainer = head.get_meta("text_box")
	head_text.add_child(UiKit.gap(2))
	head_text.add_child(UiKit.label(status, UiKit.SMALL, UiKit.FELT if c.done else UiKit.MUTED, "medium"))
	rows.append(head)
	for i in c.steps.size():
		var st: Dictionary = c.steps[i]
		var done: bool = c.done or i < step
		var current: bool = unlocked and not c.done and i == step
		var lead: Control
		if done:
			lead = UiKit.icon("check", 20, UiKit.FELT)
		elif current:
			lead = UiKit.icon("target", 20, UiKit.INK)
		else:
			lead = UiKit.icon("lock", 18, UiKit.FAINT)
		var m := UiKit.margin(16, 10, 16, 10)
		var h := UiKit.hbox(12)
		m.add_child(h)
		h.add_child(lead)
		var v := UiKit.vbox(6)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		var col := UiKit.INK if current else (UiKit.MUTED if done else UiKit.FAINT)
		v.add_child(UiKit.label(str(st.text), UiKit.BODY if current else UiKit.SMALL, col, "medium" if current else "text", true))
		if current and int(st.target) > 1:
			var bar := UiKit.progress(int(c.progress), int(st.target))
			v.add_child(bar)
		var reward := UiKit.vbox(2)    # stacked, so long reward names don't squeeze the step text
		reward.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var coins := UiKit.amount("coin", int(st.coins), UiKit.SMALL, "+", UiKit.COIN_INK if (current or not done) else UiKit.FAINT)
		coins.alignment = BoxContainer.ALIGNMENT_END
		reward.add_child(coins)
		if st.has("reward_extra"):
			var extra := UiKit.label("+ " + _extra_name(st.reward_extra), UiKit.CAPTION, UiKit.GEM, "medium")
			extra.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			reward.add_child(extra)
		h.add_child(reward)
		rows.append(m)
	var g := UiKit.group(rows)
	if not unlocked:
		g.modulate = Color(1, 1, 1, 0.75)
	return g


func _extra_name(id: String) -> String:
	if id.begins_with("title_"):
		return "title"
	if id.begins_with("badge_"):
		return "badge"
	var it := Cosmetics.find(id)
	return it.name if not it.is_empty() else id


func _reroll(slot: int, cost: int) -> void:
	if cost > 0:
		UiKit.confirm(self, "Swap this quest?", "A new daily quest costs %d coins." % cost, "Swap for %d coins" % cost, func(): _do_reroll(slot))
	else:
		_do_reroll(slot)


func _do_reroll(slot: int) -> void:
	var r: Dictionary = await Services.backend.reroll_quest(slot)
	if not r.ok:
		var msg: String = {"insufficient_coins": "Not enough coins to swap this quest", "no_options": "No other quests to swap in"}.get(r.error, "This quest can't be swapped")
		UiKit.toast(self, msg, "bad")
		return
	for c in get_children():
		c.queue_free()
	_ready()
	UiKit.toast(self, "Quest swapped", "good")
