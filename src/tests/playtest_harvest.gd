extends RefCounted
## Phase 195 — the playtest bot's fight step ends by killing a creature and harvesting its carcass. Moved out of `playtest_bot.gd` (Phase 319, line cap).

const PlayerSlice := preload("res://src/player/player_slice.gd")

## Kill `creature_key` beside the player through the real death path, harvest the body with a knife and
## check the bag holds what came off. Chances are pinned to 1 so the check does not depend on a roll.
static func run(bot: Node, creature_key: String) -> Array:
	var slice: Node = bot._root._carcass
	# #487: the host refuses a harvest by a downed body ("unavailable"), and the fight can down it. Let a
	# downed body respawn first (the kill below lands where it stands), then heal it through the admin door.
	var player = bot._root._player
	if not player.is_alive():
		await bot._until(func(): return player.is_alive(), PlayerSlice.RESPAWN_DELAY + bot.STEP_TIMEOUT_SECS)
		bot._skip_until_ms = Time.get_ticks_msec() + bot.TELEPORT_SETTLE_MS
		await bot._hold_still(3.0)
	GameBus.admin_healed.emit()
	# Phase 195 — the body is laid where the player stands at the kill, and the host range-checks the harvest
	# against it. The bot no longer rewrites the carcass's position (#493): it lets the body come to rest
	# (a fall after the fight step's teleport, a rebase) before the kill instead.
	await bot._hold_still(3.0)
	var before: int = slice.count()
	GameBus.creature_died.emit(creature_key, bot._root._player.get_position(), "player", Vector3.ZERO)
	if slice.count() != before + 1:
		return [false, "a kill left no carcass"]
	var cid: String = slice.ids().back()
	slice.pin_entry_chances(cid, 1.0)
	bot._root._inventory.add_item("SkinningKnife", 1)
	bot._clear_creatures_near_body()
	var held_before := {}
	for e: Dictionary in slice.workable_entries(cid, "knife"):
		held_before[str(e["item"])] = bot._root._inventory.get_item_count(str(e["item"]))
	# Wait for the host's verdict, not a fixed time: the action counts game-tick seconds, which a slow
	# rendered frame stretches past the wall clock.
	var verdict := []
	var on_resolved := func(_pid: String, _cid: String, reason: String, _items: Array) -> void: verdict.append(reason)
	# A hit cancels the work ("damaged"); the world's own creatures can land one mid-harvest, so a
	# cancelled try is retried and the attackers are named in the note.
	var attackers := []
	var on_damaged := func(_dmg: float, attacker_id: String, _target_id: String) -> void: attackers.append(attacker_id)
	GameBus.harvest_resolved.connect(on_resolved)
	GameBus.player_damaged.connect(on_damaged)
	var secs: float = float(GameData.HARVESTS["HarvestRules"].get("harvestSeconds"))
	var got: Array = []
	# One deadline across every try (#444): bot.HARVEST_TRIES full waits would outrun the step's own timeout.
	var deadline_ms := Time.get_ticks_msec() + int(maxf(secs * 6.0, bot.STEP_TIMEOUT_SECS) * 1000.0)
	for _try in bot.HARVEST_TRIES:
		var left := float(deadline_ms - Time.get_ticks_msec()) / 1000.0
		if left <= 0.0:
			break
		# #472 root cause of "moved": the host cancels work when the body drifts 0.6 m from where it started, and the
		# bot's body can still be settling (falling after the fight step's teleport, or a rebase) at that instant.
		# Start only once it has held still, so the origin the host records is the resting position.
		await bot._hold_still(minf(left, 3.0))
		var seen := verdict.size()
		GameBus.harvest_intent.emit(cid, "")
		await bot._until(func(): return verdict.size() > seen, left)
		for item in held_before:
			if bot._root._inventory.get_item_count(str(item)) > int(held_before[item]):
				got.append(item)
		# A cancelled try is retried, and so is "out_of_range" (#531): the body can still be settling when the
		# first try is judged, and the next try starts only after `_hold_still`. A refusal that repeats on every
		# try is still a failure the step reports.
		if not got.is_empty() or verdict.size() <= seen or not ["damaged", "moved", "out_of_range"].has(str(verdict.back())):
			break
	GameBus.harvest_resolved.disconnect(on_resolved)
	GameBus.player_damaged.disconnect(on_damaged)
	var why := str(verdict) if not verdict.is_empty() else "no verdict"
	if not attackers.is_empty():
		why += ", hit by %s" % str(attackers)
	why += ", player hp %.0f%s" % [player.get_hp(), "" if player.is_alive() else " (down)"]
	return [not got.is_empty(), "harvested %s" % str(got) if not got.is_empty() else "the bag gained nothing from the body (%s)" % why]
