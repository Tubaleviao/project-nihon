extends RefCounted
## Phase 216 — the playtest bot's `mount` step: tame a wolf, ride it and judge the cruising speed. Moved out of `playtest_bot.gd` (Phase 319, line cap).

const WaystoneSlice := preload("res://src/world/waystone_slice.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")

static func run(bot: Node) -> Array:
	var me: String = str(bot._root._registry.local_player_id)
	var chunk: Vector2i = bot._root._player.get_world_pos()["chunk"]
	# The bot's own wolf, put beside the body past the host's spawn rules: not one of the wild spawns the tower step audits
	# against the structures' circles (the tutorial's shelter has one, Phase 402).
	var in_circles: int = bot._circle_spawns.size()
	var iid: String = bot._root._creature._spawn("GraywolfPack", chunk, 98)
	bot._circle_spawns.resize(in_circles)
	if iid == "" or not bot._root._creature.mark_tamed(iid, me):
		return [false, "no wolf to tame"]
	bot._root._creature.set_instance_position(iid, bot._player_pos())
	var factor: float = float(bot._root._mount_wiring.slice.spec_of_creature("GraywolfPack").get("speedFactor", 0.0))
	GameBus.mount_intent.emit(iid, "")
	if not await bot._until(func(): return bot._root._mount_wiring.slice.is_mounted(me), bot.STEP_TIMEOUT_SECS * 0.25):
		return [false, "the host did not mount the wolf"]
	await bot._until(func(): return false, 1.0)   # the body settles after the mount; the start is read after it
	bot._key(KEY_W, true)
	await bot._until(func(): return false, 0.5)   # up to speed before the clock starts
	var start: Dictionary = bot._root._player.get_world_pos()
	var t0 := Time.get_ticks_msec()
	# Cruising speed: the median of the speeds over 0.5 s legs that moved (a tree or a ledge on the line stalls a leg,
	# and the ride is judged on how fast the mount goes, not on the terrain between the two points).
	var legs: Array = []
	# Legs are timed on the physics clock: under the software-rendered fallback the frame rate drops and physics
	# runs slower than the wall clock, which would read as a slow mount.
	var tps := float(Engine.physics_ticks_per_second)
	var last := [bot._root._player.get_world_pos(), Engine.get_physics_frames()]
	var throws := [0]   # an Array: a lambda captures an int by value, so += 1 inside it was never seen here
	# Path ridden on the mounted legs, the same way. The ride is judged on it, not on the straight line from the
	# start: each stall on a tree turns the wolf 0.9 rad, and on PR #563's CI run the straight-line distance
	# reached 173 m in 45 s while the wolf cruised at 9.3 m/s.
	var ridden := [0.0]
	# Who threw the rider, for the report: a landed hit on the wolf ends the ride (Phase 216 spec).
	var hitters := {}
	var on_hit := func(attacker: String, defender: String, outcome: String, damage: float) -> void:
		if defender == iid and outcome != "miss" and damage > 0.0:
			hitters[attacker] = int(hitters.get(attacker, 0)) + 1
	GameBus.combat_hit_resolved.connect(on_hit)
	# Why the host put the rider on foot or refused a remount, for the report.
	var answers := {}
	var on_resolved := func(pid: String, action: String, ok: bool, reason: String) -> void:
		if pid == me:
			var k := "%s:%s" % [action, "ok" if ok else reason]
			answers[k] = int(answers.get(k, 0)) + 1
	GameBus.mount_resolved.connect(on_resolved)
	var was_on := [true]
	# Where the wolf last stood mounted: a ride into water puts the rider on foot (the wolf's terrain is
	# ground only) and every remount there is refused as terrain, so a throw stands the rider back here,
	# turned around (Phase 261's newcomer grounds put the pinned spawn beside water).
	var dry := [start]
	var rode: bool = await bot._until(func():
		bot._root._player.set_hp(PlayerSlice.MAX_HP)
		var now_ms := Engine.get_physics_frames()
		if not bot._root._mount_wiring.slice.is_mounted(me):
			# A creature hit the wolf and threw the rider (Phase 216 spec): get back on, and drop the leg that
			# was on foot so the cruising speed is judged on the mounted legs only.
			if bool(was_on[0]):
				throws[0] = int(throws[0]) + 1
				bot._teleport_to((dry[0] as Dictionary)["chunk"], (dry[0] as Dictionary)["local"])
				bot._root._player._pivot.rotate_y(PI)
			was_on[0] = false
			# The wolf may have been knocked or wandered off while the rider was on foot: stand it beside
			# them again, or the remount is refused as too_far.
			bot._root._creature.set_instance_position(iid, bot._player_pos())
			GameBus.mount_intent.emit(iid, "")
			last[0] = bot._root._player.get_world_pos()
			last[1] = now_ms
		elif not bool(was_on[0]):
			was_on[0] = true
			last[0] = bot._root._player.get_world_pos()
			last[1] = now_ms
		elif float(now_ms - int(last[1])) / tps >= 0.5:
			var here: Dictionary = bot._root._player.get_world_pos()
			var leg: float = WaystoneSlice.distance_m(here, last[0]) / (float(now_ms - int(last[1])) / tps)
			legs.append(leg)
			ridden[0] = float(ridden[0]) + WaystoneSlice.distance_m(here, last[0])
			dry[0] = last[0]   # the start of a leg that ended mounted: the wolf stood there on ground
			if leg < 1.0:
				bot._root._player._pivot.rotate_y(0.9)   # stalled on a tree or a ledge: turn and go on
			last[0] = here
			last[1] = now_ms
		return float(ridden[0]) >= bot.MOUNT_RIDE_M, bot.MOUNT_RIDE_SECS)
	bot._key(KEY_W, false)
	GameBus.combat_hit_resolved.disconnect(on_hit)
	GameBus.mount_resolved.disconnect(on_resolved)
	var metres: float = WaystoneSlice.distance_m(bot._root._player.get_world_pos(), start)
	var moving: Array = legs.filter(func(v: float) -> bool: return v >= 1.0)
	moving.sort()
	var avg: float = float(moving[moving.size() / 2]) if not moving.is_empty() else 0.0
	GameBus.dismount_intent.emit("")
	var off: bool = await bot._until(func(): return not bot._root._mount_wiring.slice.is_mounted(me), bot.STEP_TIMEOUT_SECS * 0.25)
	var need: float = factor * PlayerSlice.SPEED * bot.MOUNT_SPEED_SLACK
	var ok: bool = rode and off and factor > 1.0 and avg >= need and float(ridden[0]) < bot.MOUNT_RIDE_M * 2.0
	return [ok, "rode %.0f m (%.0f m from the start), cruising at %.1f m/s (need %.1f, median of %d moving legs of %d), dismounted %s, thrown %d times by %s, host answers %s" % [float(ridden[0]), metres, avg, need, moving.size(), legs.size(), str(off), int(throws[0]), str(hitters), str(answers)]]
