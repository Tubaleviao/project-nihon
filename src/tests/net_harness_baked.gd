extends RefCounted
## Phase 387 — the harness's second scenario (`--net-harness-baked`, `NET_HARNESS_WORLD=baked tools/net_harness.sh`): a
## world with a planet bake, which the main scenario's 40,000 km planet is too large to have. The client joins beside
## an area-of-interest boundary and walks over it and back. Each crossing brings a re-scope snapshot, which names the
## seed again: the client must keep the bake it has, and draw no frame over the budget while it does.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const NetworkingSlice := preload("res://src/networking/networking_slice.gd")
const LateSteps := preload("res://src/tests/net_harness_steps.gd")

const ARG := "--net-harness-baked"
const STEP := "baked_rescope_walk"
const DETAIL := "crossed-twice-one-bake"
const SEED := 387
const CIRCUMFERENCE_KM := 800.0   # 400 x 200 cells: a bake GDScript makes in seconds
const SIDE_M := 5.0               # the walk's ends, this far on either side of the boundary
const LEG_M := 1.0                # one report's walk, under the host's walking cap
const LEG_S := 0.25
const FRAME_BUDGET_MS := 250.0

static func wanted() -> bool:
	return ARG in OS.get_cmdline_user_args()

static func steps() -> Array:
	return [{ "name": "handshake", "compare": true }, { "name": "snapshot_complete", "compare": true }, { "name": STEP, "compare": true }]

func run(h: Node) -> void:
	if h._role == "host":
		if not _boot_host(h):
			h._report(STEP, "fail", "no_baked_land_beside_a_boundary")
			h._finish()
			return
	else:
		h._report_actual = true
		h._root._player.render_visuals = false   # as the main scenario: only the walk below reports a position
		h._root._networking.claimed_player_id = h.SPOOFED_ID
		h._root._snapshot_pending = true
		if LateSteps.join_host(h) != OK:
			h._report("handshake", "fail", "join_failed")
			h._finish()
			return
	await h._step_handshake()
	await h._step_snapshot_complete()
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)
	h._finish()

func _boot_host(h: Node) -> bool:
	h._fresh_save_dir()
	TerrainSlice.set_world_circumference(CIRCUMFERENCE_KM, false)
	var terrain: Node = h._root._terrain
	terrain.set_world_seed(SEED)
	var at: Variant = _spot(terrain)
	if at == null:
		return false
	h._root._boot_server()
	h._root._registry.set_spawn_placer(func(_player_id: String, _code: String) -> Dictionary:
		return { "position": at, "source": "search", "message": "" })
	return terrain.has_planet_bake() and int(terrain.get_world_seed()) == SEED

## A dry, gentle strip across an area boundary, west end first; null when there is none near the origin.
func _spot(terrain: Node) -> Variant:
	for i in range(-40, 40):
		var x := NetworkingSlice.AOI_RADIUS * float(i)
		for j in range(-40, 40):
			var z := NetworkingSlice.AOI_RADIUS * (float(j) + 0.5)
			var a: float = terrain.get_height_at(Vector2(x - SIDE_M, z))
			var b: float = terrain.get_height_at(Vector2(x + SIDE_M, z))
			if minf(a, b) > WorldShape.sea_level() + 3.0 and absf(a - b) < 2.0:
				return Vector3(x - SIDE_M, a + 1.0, z)
	return null

func _host(h: Node) -> void:
	var net: Node = h._root._networking
	var peer: int = h._peer_id()
	var seen: Array = []
	var on_state := func(from_peer: int, pos: Vector3) -> void:
		var region: Vector2i = net.aoi_region(pos)
		if from_peer == peer and (seen.is_empty() or seen.back() != region):
			seen.append(region)
	GameBus.remote_player_state.connect(on_state)
	var done: bool = await h._await_until(func() -> bool: return seen.size() >= 3 and seen[-1] == seen[-3], h._step_timeout() * 4.0)
	GameBus.remote_player_state.disconnect(on_state)
	await h._await_link_drained()
	await h._await_settle(3.0 * h._time_scale)   # the client is still counting the second snapshot
	h._report(STEP, h.verdict(done, true), DETAIL if done else "regions%d" % seen.size())

func _client(h: Node) -> void:
	var root: Node = h._root
	var terrain: Node = root._terrain
	var player: Node = root._player
	await h._await_until(func() -> bool: return root._chunk_manager.is_chunk_built(player.get_world_pos()["chunk"]), h._step_timeout())
	await h._await_settle(4.0 * h._time_scale)   # the join's own chunk window is not the subject
	var table: Dictionary = Hydrology._baked
	var baked: bool = terrain.has_planet_bake()
	var snaps := [0]
	var on_snapshot := func(_data: Dictionary) -> void: snaps[0] += 1
	GameBus.world_snapshot_received.connect(on_snapshot)
	var frames := [Time.get_ticks_usec(), 0.0]
	var on_frame := func() -> void:
		var now := Time.get_ticks_usec()
		frames[1] = maxf(frames[1], (now - int(frames[0])) / 1000.0)
		frames[0] = now
	h.get_tree().process_frame.connect(on_frame)
	var from: Vector3 = WorldPos.to_scene(player.get_world_pos(), Vector2i.ZERO)
	var crossed := 0
	for ends in [[from.x, from.x + 2.0 * SIDE_M], [from.x + 2.0 * SIDE_M, from.x]]:
		var before: int = snaps[0]
		await _walk(h, float(ends[0]), float(ends[1]), from.z)
		if await h._await_until(func() -> bool: return snaps[0] > before, h._step_timeout()):
			crossed += 1
		await h._await_settle(1.0 * h._time_scale)   # the snapshot is applied in the frames after it
	h.get_tree().process_frame.disconnect(on_frame)
	GameBus.world_snapshot_received.disconnect(on_snapshot)
	var kept: bool = is_same(Hydrology._baked, table) and not terrain.bake_pending
	print("net-harness: baked walk: %d snapshots, slowest frame %.1f ms (budget %.0f)" % [snaps[0], frames[1], FRAME_BUDGET_MS])
	var ok: bool = baked and kept and crossed == 2 and frames[1] <= FRAME_BUDGET_MS
	h._report(STEP, h.verdict(ok, true), DETAIL if ok else "baked%d-kept%d-crossed%d-frame%dms" % [int(baked), int(kept), crossed, roundi(frames[1])])

func _walk(h: Node, x0: float, x1: float, z: float) -> void:
	var legs := maxi(1, ceili(absf(x1 - x0) / LEG_M))
	for i in range(0, legs + 1):
		var x := lerpf(x0, x1, float(i) / float(legs))
		h._root._player.place_at_world_pos(WorldPos.from_world(x, h._root._voxel.get_voxel_height_at(Vector2(x, z)) + 1.0, z))
		h._report_position()
		await h._await_settle(LEG_S)
