## Net harness steps for the vehicles (Phase 234), split out of `net_harness.gd` for its line cap. Each takes the
## running harness `h` and uses its role, root, waits and report exactly as a step there does.
extends RefCounted

const WorldPos := preload("res://src/terrain/world_pos.gd")
const VehicleSlice := preload("res://src/world/vehicle_slice.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const CraftCatalog := preload("res://src/crafting/craft_catalog.gd")
const LateSteps := preload("res://src/tests/net_harness_steps.gd")

## Phase 234 — a raft crosses a lake. The host hands the client its materials and a carpentry bench beside its body;
## the client crafts the raft (RecipeRaft), places it 3 m ahead, boards it and walks east 50 m. The host lays a strip of
## 1 m water from 2 m to 40 m east of the client's body (after the craft) and drives the raft at its water speed until
## the shore beaches it, and the client is taken off. Mid-crossing the client sends a forged `vehicle_moved` (+100 m);
## the host must ignore it and must never move the raft faster than its water speed per frame. Both sides report the
## raft's final position to 0.1 m, which the harness compares.
const TAG := "vehicle_crossing"
const DETAIL := "vehicle_crossed_and_beached"
const RAFT_ITEM := "Raft"
const RAFT_KIND := "raft"
const RAFT_RECIPE := "RecipeRaft"
const RAFT_TECH := "TechBasicCarpentry"
const THORNWOOD := "Thornwood"
const DUSKFIBER := "Duskfiber"
const THORNWOOD_COST := 6
const DUSKFIBER_COST := 3
const BENCH_TYPE := "carpentry bench"
const BENCH_OFFSET := Vector3(-1.5, 0.0, 0.0)
const LAKE_FROM_M := 2.0
const LAKE_TO_M := 40.0
const WALK_M := 50.0
const WALK_LEG_M := 0.3
const WALK_LEG_S := 0.1
const WALK_BACK_M := 0.6
const WALK_BACK_S := 0.2
const DRAFT_M := 0.3
const MIN_MOVED_M := 30.0
const FORGE_M := 100.0
const STILL_SECS := 1.0

## A vehicle's position record as a Vector3 (the harness's assertions are metres near the lake, well inside float32).
static func _at(rec: Dictionary) -> Vector3:
	var local: Vector3 = rec["local"]
	return Vector3(VehicleSlice.abs_x(rec), local.y, VehicleSlice.abs_z(rec))

## Host: put a carpentry bench behind the body, clearing any nearer station the way `station_craft` does.
static func _place_bench(root: Node, at: Vector3) -> String:
	for st: Dictionary in root._station.get_all_stations():
		var sp: Variant = st.get("position", null)
		if sp is Vector3 and (sp as Vector3).distance_to(at) <= CraftCatalog.INTERACT_REACH + 1.0:
			root._station.remove_station(str(st["id"]))
	return root._station.place_station(BENCH_TYPE, at + BENCH_OFFSET)

## Client: send a `vehicle_moved` that puts the raft FORGE_M further east than it is. The host has no packet that carries
## a vehicle position, so it must drop this.
static func _forge(root: Node, slice: Node, vid: String) -> bool:
	if vid == "" or slice.get_vehicle(vid).is_empty():
		return false
	var fake: Dictionary = slice.entry(vid)
	fake["pos"] = WorldPos.to_wire(_at(slice.world_record(vid)) + Vector3(FORGE_M, 0.0, 0.0))
	root._networking._broadcast({ "type": "vehicle_moved", "vehicle": fake })
	return true

func vehicle_crossing(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

## Host: bench beside the client, wait for the craft, lay the lake under the client, watch the crossing end, then take
## the lake and the raft back.
func _host(h: Node) -> void:
	var root: Node = h._root
	var slice: Node = root._vehicle_wiring.slice
	var bound: String = h._live_bound_id()
	var pack: Node = root._registry.get_inventory(bound) if bound != "" else null
	if pack == null:
		h._report(TAG, "fail", "no_owner")
		return
	var peer: int = h._peer_id()
	root._networking._teleport_pending.erase(peer)   # a pending teleport of an earlier step is not this step's correction
	# A speed granted by an earlier step would change the walk: this step walks as a plain walker, and the moves go back after.
	var moves: Dictionary = root._chat.admin_moves_of(bound).duplicate()
	root._chat._send_moves(bound, 1.0, false)
	var real_depth: Callable = slice.depth_at
	var real_level: Callable = slice.level_at
	var detail := "no_client"
	var ok := false
	var vid := ""
	# The client crafts the raft; the host only supplies the materials, the tech and a bench.
	var crafted_seen := { "ok": false }
	var on_craft := func(r: Dictionary) -> void:
		if str(r.get("player_id", "")) == bound and str(r.get("recipe_id", "")) == RAFT_RECIPE and bool(r.get("success", false)):
			crafted_seen["ok"] = true
	var keep_clear := func() -> void: LateSteps._clear_creatures_near(h, bound)
	keep_clear.call()
	h.get_tree().process_frame.connect(keep_clear)
	GameBus.craft_resolved.connect(on_craft)
	# Wait for the client to reach this step: materials pushed earlier land in the previous step's pack count.
	if not await h._await_client_ready(TAG, bound):
		GameBus.craft_resolved.disconnect(on_craft)
		h.get_tree().process_frame.disconnect(keep_clear)
		root._chat._send_moves(bound, float(moves.get("speed", 1.0)), bool(moves.get("fly", false)))
		h._report(TAG, "fail", "client_not_ready")
		return
	pack.add_item(THORNWOOD, THORNWOOD_COST)
	pack.add_item(DUSKFIBER, DUSKFIBER_COST)
	root._technology.learn("technology", RAFT_TECH, bound)
	root._chest_wiring._push_inventory(bound)
	var came: bool = await h._await_client_ready(TAG, bound)
	await h._await_settle(1.0 * h._time_scale)
	var at: Variant = root._chest_wiring.player_pos(bound)
	var crafted := false
	if came and at is Vector3:
		var bench: String = _place_bench(root, at as Vector3)
		crafted = bench != "" and await h._await_until(func() -> bool: return bool(crafted_seen["ok"]), h._step_timeout() * 3.0)
		if bench != "":
			root._station.remove_station(bench)
	GameBus.craft_resolved.disconnect(on_craft)
	h.get_tree().process_frame.disconnect(keep_clear)
	# The rider's exact record (#822): x is read as a 64-bit absolute, the water's surface from its local height.
	var rider: Dictionary = VehicleSlice.rider_record(root._vehicle_wiring._rider_position(bound)) if crafted else {}
	if crafted and not rider.is_empty():
		var ax: float = VehicleSlice.abs_x(rider)
		# Only the water under the vehicle is faked: the rest of the world (the client's ground) is untouched.
		var lake := func(x: float, _z: float) -> float:
			return 1.0 if x >= ax + LAKE_FROM_M and x <= ax + LAKE_TO_M else 0.0
		slice.depth_at = lake
		# The water's surface is the client's height, so the raft is within a boarding step of the body.
		var surface: float = (rider["local"] as Vector3).y
		slice.level_at = func(_x: float, _z: float) -> float: return surface
		var boarded: bool = await h._await_until(func() -> bool: return slice.is_aboard(bound), h._step_timeout() * 4.0)
		vid = slice.vehicle_of(bound)
		var start := Vector3.ZERO
		if boarded and not slice.get_vehicle(vid).is_empty():
			start = _at(slice.world_record(vid))
		# Per-frame displacement of the raft while it is aboard: `excess` is the worst amount a frame's move beats
		# waterSpeed * dt * 1.5 + 0.05 m (a teleport would show as ~100 m).
		var max_speed := float(VehicleRules.spec(RAFT_KIND).get("waterSpeed", 0.0))
		var track := { "last": Vector2.ZERO, "excess": -INF, "frames": 0, "prev_dt": 0.0 }
		var on_frame := func() -> void:
			if slice.get_vehicle(vid).is_empty():
				return
			var p := _at(slice.world_record(vid))
			var cur := Vector2(p.x, p.z)
			if int(track["frames"]) > 0:
				# The raft moved in the previous frame's tick, so a hitch frame (slow runner) is followed by a short delta:
				# the larger of the two deltas bounds the move.
				var limit := max_speed * maxf(h.get_process_delta_time(), float(track["prev_dt"])) * 1.5 + 0.05
				track["excess"] = maxf(float(track["excess"]), cur.distance_to(track["last"]) - limit)
			track["last"] = cur
			track["prev_dt"] = h.get_process_delta_time()
			track["frames"] = int(track["frames"]) + 1
		if boarded:
			h.get_tree().process_frame.connect(on_frame)
		var off: bool = boarded and await h._await_until(func() -> bool: return not slice.is_aboard(bound), h._step_timeout() * 6.0)
		await h._await_settle(1.0 * h._time_scale)   # the raft is beached and nobody drives it now
		var final := start
		var have: bool = vid != "" and not slice.get_vehicle(vid).is_empty()
		if have:
			final = _at(slice.world_record(vid))
		var moved: float = Vector2(final.x - start.x, final.z - start.z).length()
		var beached: bool = lake.call(final.x, final.z) >= DRAFT_M
		await h._await_settle(2.5 * h._time_scale)   # the client's forged position (sent mid-crossing) has landed by now
		var end := _at(slice.world_record(vid)) if have else final
		var ignored: bool = have and end == final
		if boarded:
			h.get_tree().process_frame.disconnect(on_frame)
		var no_teleport: bool = int(track["frames"]) > 1 and float(track["excess"]) <= 0.0
		ok = boarded and off and moved >= MIN_MOVED_M and beached and ignored and no_teleport
		if ok:
			detail = "%s_at_%.1f_%.1f" % [DETAIL, end.x, end.z]
		else:
			detail = "boarded%d-off%d-moved%d-beached%d-ignored%d-notele%d" % [int(boarded), int(off), int(moved), int(beached), int(ignored), int(no_teleport)]
			if not no_teleport:   # #844: the worst per-frame excess and the frame count, to tell a hitch from a teleport
				detail += "-excess%.2fm-frames%d" % [float(track["excess"]), int(track["frames"])]
	else:
		detail = "came%d-crafted%d" % [int(came), int(crafted)]
	slice.depth_at = real_depth
	slice.level_at = real_level
	if vid != "" and not slice.get_vehicle(vid).is_empty():
		slice.pick_up(bound, vid)   # the raft goes back into the owner's pack; the client's copy is dropped with it
	root._chest_wiring._push_inventory(bound)
	root._chat._send_moves(bound, float(moves["speed"]), bool(moves["fly"]))
	h._report(TAG, h.verdict(ok, true), detail)

## Client: craft the raft at the host's bench, place it ahead, board, walk 50 m east with it (forging a position
## mid-crossing), wait for the host's copy of the raft to stop, then walk back.
func _client(h: Node) -> void:
	var root: Node = h._root
	var inv: Node = root._inventory
	var player: Node = root._player
	var voxel: Node = root._voxel
	var ui: Node = root._ui
	var vw: Object = root._vehicle_wiring   # a RefCounted wiring, not a Node
	var slice: Node = vw.slice
	var resolved: Array = []
	var on_resolved := func(_pid: String, action: String, ok_: bool, reason: String) -> void:
		resolved.append("%s-%s" % [action, "ok" if ok_ else reason])
	GameBus.vehicle_resolved.connect(on_resolved)
	# Report where the body really is, so the host stands the bench beside it.
	var ready_state := {}
	if not await h._await_until(func() -> bool:
			h._announce_ready(TAG, ready_state)
			return inv.get_item_count(THORNWOOD) >= THORNWOOD_COST and inv.get_item_count(DUSKFIBER) >= DUSKFIBER_COST and root._technology.is_unlocked(RAFT_TECH), h._step_timeout() * 2.0):
		GameBus.vehicle_resolved.disconnect(on_resolved)
		h._report(TAG, "fail", "no_inputs")
		return
	h._report_actual = true
	h._report_position()
	await h._await_settle(2.0 * h._time_scale)
	var announced := {}
	var found: bool = await h._await_until(func() -> bool:
		h._announce_ready(TAG, announced)
		return player.interact_station() != "", h._step_timeout() * 4.0)
	var sid: String = player.interact_station() if found else ""
	if sid != "":
		GameBus.station_window_requested.emit(sid)   # what the interact input sends at a crafting station
	var opened: bool = sid != "" and ui.is_window_open("station")
	var listed := false
	if opened:
		for c: Dictionary in ui.station_window.cards():
			listed = listed or str(c["id"]) == RAFT_RECIPE
	var sent := 0
	if listed:
		ui.station_window.select(RAFT_RECIPE)
		sent = ui.station_window.craft_selected()
	var made: bool = sent == 1 and await h._await_until(func() -> bool: return inv.get_item_count(RAFT_ITEM) >= 1, h._step_timeout() * 3.0)
	# The host lays the lake right after its craft check; the raft is placed only once the water is there.
	if made:
		await h._await_settle(2.0 * h._time_scale)
	var find := func() -> String:
		for id: String in slice.all_vehicles():
			if str(slice.get_vehicle(id).get("kind", "")) == RAFT_KIND:
				return id
		return ""
	GameBus.vehicle_intent.emit("place", { "item": RAFT_ITEM, "ox": 3.0, "oz": 0.0, "heading": 0.0 }, "")
	var placed: bool = made and await h._await_until(func() -> bool: return find.call() != "", h._step_timeout() * 3.0)
	var vid: String = find.call()
	var boarded := false
	if placed:
		await h._await_settle(0.5 * h._time_scale)   # the host spaces one rider's intents (a board this soon is refused as "rate")
		GameBus.vehicle_intent.emit("board", { "id": vid }, "")
		boarded = await h._await_until(func() -> bool: return vw.local_vehicle_id() == vid, h._step_timeout() * 3.0)
	var here: Vector3 = player.get_position()
	var x0 := here.x
	var z0 := here.z
	var walked := false
	var disembarked := false
	var forged := false
	if boarded:
		var legs := maxi(1, ceili(WALK_M / WALK_LEG_M))
		var forge_leg := maxi(1, legs / 2)
		for i in range(1, legs + 1):
			var x := minf(x0 + WALK_LEG_M * float(i), x0 + WALK_M)
			player.place_at_world_pos(WorldPos.from_world(x, voxel.get_voxel_height_at(Vector2(x, z0)) + 1.0, z0))
			h._report_position()
			if i == forge_leg:
				forged = _forge(root, slice, vid)   # mid-crossing: the raft is under way
			await h._await_settle(WALK_LEG_S)
		walked = true
		# The host beaches the raft at the shore and takes this body off it.
		disembarked = await h._await_until(func() -> bool: return vw.local_vehicle_id() == "", h._step_timeout() * 4.0)
	# Once the raft has stopped, the copy this side holds must hold still too; its position is the step's verdict.
	var end_c := Vector3.ZERO
	var settled := false
	if disembarked and vid != "":
		var still := { "p": Vector3(-1.0e30, 0.0, 0.0), "t": Time.get_ticks_msec() }
		settled = await h._await_until(func() -> bool:
			if slice.get_vehicle(vid).is_empty():
				return false
			var p := _at(slice.world_record(vid))
			var now := Time.get_ticks_msec()
			if p != still["p"]:
				still["p"] = p
				still["t"] = now
				return false
			return now - int(still["t"]) >= int(STILL_SECS * 1000.0 * h._time_scale)
		, h._step_timeout() * 3.0)
		if settled:
			end_c = _at(slice.world_record(vid))
	# Walk back to where the step began, so the reports after it are not a jump.
	var here2: Vector3 = player.get_position()
	var legs_back := maxi(1, ceili(absf(here2.x - x0) / WALK_BACK_M))
	for i in range(1, legs_back + 1):
		var bx := lerpf(here2.x, x0, float(i) / float(legs_back))
		player.place_at_world_pos(WorldPos.from_world(bx, voxel.get_voxel_height_at(Vector2(bx, z0)) + 1.0, z0))
		h._report_position()
		await h._await_settle(WALK_BACK_S)
	h._report_actual = false
	h._report_position()
	GameBus.vehicle_resolved.disconnect(on_resolved)
	var ok: bool = made and placed and boarded and walked and disembarked and forged and settled
	var why := "_".join(resolved) if not resolved.is_empty() else "none"
	if ok:
		h._report(TAG, h.verdict(ok, true), "%s_at_%.1f_%.1f" % [DETAIL, end_c.x, end_c.z])
	else:
		h._report(TAG, h.verdict(ok, true), "made%d-placed%d-boarded%d-walked%d-off%d-forged%d-settled%d-resolved_%s" % [int(made), int(placed), int(boarded), int(walked), int(disembarked), int(forged), int(settled), why])
