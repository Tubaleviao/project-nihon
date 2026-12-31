extends RefCounted
## Phase 402 — net-harness step `wall_placed_synced`: the client, a hammer worn and logs selected, asks for a wall. A second
## player, joined from the client's process with a connection and a key of its own, is told of it too. The host, the client
## and the second player must hold the same cells (both reports carry their digest, which the driver compares). A wall the
## host refuses is shown at once and rolled back whole.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const BuildPlacement := preload("res://src/terrain/build_placement.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")

const TAG := "wall_placed_synced"
const DETAIL := "wall-%s-refused-rolled-back"
const HAMMER := "StoneHammer"
const WOOD := "Thornwood"
const LOGS := 40   # a wall on uneven ground fills down to it: up to 14 logs, and there are two
## Metres from the client's body the wall is tried at, the first that fits taken; and a spot past the host's reach (60 m).
const OFFSETS := [Vector2(4, 0), Vector2(-4, 0), Vector2(0, 5), Vector2(0, -5), Vector2(7, 4), Vector2(-7, 4), Vector2(7, -5), Vector2(-7, -5)]
const FAR_M := 66.0

## The second player: the shipped client wire, keeping the pieces the host tells it of.
class Second:
	extends "res://src/tests/stress_bot_slice.gd"
	var pieces: Array = []

	func _route_h2c(payload: Dictionary) -> void:
		if str(payload.get("type", "")) == "block_changed" and str(payload.get("action", "")) == "piece":
			pieces.append([_vec3(payload.get("position", [])), str(payload.get("material", ""))])
		else:
			super._route_h2c(payload)

## The second player in its own multiplayer branch, laid out as the main tree's slice (the RPC path must match).
static func _make_second(h: Node) -> Array:
	var holder := Node.new()
	holder.name = "wall_watcher"
	h.add_child(holder)
	h.get_tree().set_multiplayer(SceneMultiplayer.new(), holder.get_path())
	var game := Node.new()
	game.name = "Node"
	holder.add_child(game)
	var root := Node.new()
	root.name = "GameRoot"
	game.add_child(root)
	var slice := Second.new()
	slice.name = "networking_slice"
	root.add_child(slice)
	slice._m3.player_key = PlayerKey.ephemeral()
	return [holder, slice]

## A short name for the built slabs of `voxel` on `tiles`: every solid slab of the wood, in one order.
static func digest(voxel: Node, tiles: Array) -> String:
	var cells: Array = []
	for t: Vector2i in tiles:
		for run: Dictionary in voxel.get_runs_at_tile(t):
			if str(run.get("material", "")) == WOOD:
				for k in range(BuildPieces.steps_of(run["bottom"]), BuildPieces.steps_of(run["top"])):
					cells.append([t.x, t.y, k])
	cells.sort()
	return "%d-%s" % [cells.size(), str(cells).md5_text().left(8)]

static func tiles_of(text: String) -> Array:
	return (BuildPlacement.decode(text).get("cells", []) as Array).map(func(sp: Array) -> Vector2i: return sp[0])

func wall_placed_synced(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var bound: String = h._live_bound_id()
	if bound == "":
		h._report(TAG, "fail", "no_bound_peer")
		return
	var pack: Node = h._root._registry.get_inventory(bound)
	var had: Dictionary = pack.get_contents().duplicate()
	pack.replace_contents({ HAMMER: 1, WOOD: LOGS })   # room for the logs; what the earlier steps left comes back after
	h._root._chest_wiring._push_inventory(bound)
	var walls: Array = []
	var reasons: Array = []
	var on_changed := func(action: String, _p: Vector3, _n: Vector3, text: String) -> void:
		if action == "piece":
			walls.append(text)
	var on_answer := func(pid: String, _a: String, ok: bool, reason: String) -> void:
		if pid == bound and not ok:
			reasons.append(reason)
	GameBus.block_changed.connect(on_changed)
	GameBus.structure_resolved.connect(on_answer)
	var refused: bool = await h._await_until(func() -> bool: return walls.size() == 1 and reasons.has("out_of_reach"), h._step_timeout() * 8.0)
	GameBus.block_changed.disconnect(on_changed)
	GameBus.structure_resolved.disconnect(on_answer)
	var held := digest(h._root._voxel, tiles_of(walls[0])) if not walls.is_empty() else "none"
	var paid: int = LOGS - int(pack.get_item_count(WOOD))
	var cost := BuildPlacement.items_for(WOOD, BuildPieces.count(BuildPlacement.decode(walls[0]).get("cells", []))) if not walls.is_empty() else -1
	pack.replace_contents(had)
	h._root._chest_wiring._push_inventory(bound)   # the client goes on once it has this pack back
	await h._await_settle(1.5 * h._time_scale)
	var ok: bool = refused and walls.size() == 1 and paid == cost
	h._report(TAG, h.verdict(ok, true), DETAIL % held if ok else "walls%d-reasons%s-paid%dof%d-held_%s" % [walls.size(), ",".join(reasons), paid, cost, held])

func _client(h: Node) -> void:
	var made := _make_second(h)
	var holder: Node = made[0]
	var second: Node = made[1]
	var said := await _wall(h, second)
	second.leave()   # a graceful goodbye, so the next steps find the client alone with the host
	await h._await_until(func() -> bool: return second._peer == null or second._peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED, h._step_timeout())
	await h._await_settle(1.0 * h._time_scale)
	second.disconnect_all()
	holder.queue_free()
	var inv: Node = h._root._inventory   # the next step spends logs: not the ones the host is still counting
	await h._await_until(func() -> bool: return inv.get_item_count(WOOD) < LOGS - 14, h._step_timeout() * 2.0)
	h._report(TAG, h.verdict(said.begins_with("wall-"), true), said)

func _wall(h: Node, second: Node) -> String:
	var voxel: Node = h._root._voxel
	var inv: Node = h._root._inventory
	var a := NetAddress.parse(str(h._root._host_address))
	if second.connect_to(str(a["host"]), int(a["port"])) != OK:
		return "second_no_socket"
	var asked := [Time.get_ticks_msec()]
	if not await h._await_until(func() -> bool:
		if not second.joined and second._peer != null and second._peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
				and Time.get_ticks_msec() - int(asked[0]) > 1000:
			asked[0] = Time.get_ticks_msec()
			second.request_handshake()
		return second.joined and second.snapshot_done, h._step_timeout() * 4.0):
		return "second_not_joined%d-snapshot%d" % [int(second.joined), int(second.snapshot_done)]
	# The hammer worn, then the logs' box selected: the block box leaves the worn hammer in the hand.
	if not await h._await_until(func() -> bool: return inv.get_item_count(HAMMER) >= 1 and inv.get_item_count(WOOD) == LOGS, h._step_timeout() * 2.0):
		return "no_logs"
	GameBus.equip_intent.emit("", "MainHand", HAMMER)
	await h._await_settle(0.5 * h._time_scale)
	GameBus.held_item_intent.emit(HAMMER, "")
	if not await h._await_until(func() -> bool: return str(inv.held_for_work("build")) == HAMMER, h._step_timeout() * 2.0):
		return "hammer_not_held"
	await h._await_settle(0.5 * h._time_scale)
	GameBus.held_item_intent.emit(WOOD, "")
	var had_material: String = voxel.get_place_material()
	voxel.set_place_material(WOOD)
	await h._await_settle(1.0 * h._time_scale)
	if str(inv.held_for_work("build")) != HAMMER:
		return "logs_took_the_hand"
	var acks := {}
	var on_ack := func(seq: int, accepted: bool, _span: Dictionary) -> void: acks[seq] = accepted
	GameBus.block_edit_acked.connect(on_ack)
	var out := await _place_both(h, voxel, second, acks)
	GameBus.block_edit_acked.disconnect(on_ack)
	voxel.set_place_material(had_material)
	return out

## Ask for a wall whose first column stands `off` metres from the body, as the ghost's click does. Its answer and sequence.
func _ask(h: Node, voxel: Node, off: Vector2) -> Dictionary:
	var body: Vector3 = h._root._player.get_position()
	var tile := Vector2i(floori((body.x + off.x) / VoxelSlice.TILE_SIZE), floori((body.z + off.y) / VoxelSlice.TILE_SIZE))
	var k := BuildPieces.steps_of(voxel.column_top_at_tile(tile))
	var ans: Dictionary = voxel._edit._place.piece_answer("wall", tile, k, 0, WOOD, "")
	if str(ans["reason"]) != "":
		return ans
	GameBus.block_piece_requested.emit("wall", 0, BuildPlacement.anchor_pos(tile, k), "", BuildPlacement.anchor_exact(tile, k))
	ans["seq"] = int(voxel._predict._next_seq)
	ans["shown"] = voxel._predict.is_pending(ans["seq"])
	return ans

func _place_both(h: Node, voxel: Node, second: Node, acks: Dictionary) -> String:
	var wall := {}
	var why: Array = []
	for off: Vector2 in OFFSETS:
		var got := _ask(h, voxel, off)
		if str(got["reason"]) != "":
			why.append(str(got["reason"]))
			continue
		await h._await_until(func() -> bool: return acks.has(got["seq"]), h._step_timeout() * 2.0)
		await h._await_settle(0.5 * h._time_scale)
		if bool(acks.get(got["seq"], false)):
			wall = got
			break
		why.append("host")
	if wall.is_empty():
		return "no_wall:%s" % ",".join(why)
	var tiles: Array = (wall["cells"] as Array).map(func(sp: Array) -> Vector2i: return sp[0])
	var mine := digest(voxel, tiles)
	# The second player's own world: the same ground, the piece as its own wire brought it.
	var told: bool = await h._await_until(func() -> bool: return second.pieces.size() == 1, h._step_timeout() * 2.0)
	var theirs := "untold"
	if told:
		var world := VoxelSlice.new()
		for t: Vector2i in tiles:
			var ckey: String = VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(t))
			world._heightmaps[ckey] = voxel._heightmaps[ckey]
		world.apply_block_change("piece", second.pieces[0][0], Vector3.UP, second.pieces[0][1])
		theirs = digest(world, tiles)
		world.free()
	# A wall past the host's reach: shown at once, refused, gone.
	var far := _ask(h, voxel, Vector2(FAR_M, 0.0))
	if str(far["reason"]) != "":
		return "far_wall:%s" % str(far["reason"])
	var far_tiles: Array = (far["cells"] as Array).map(func(sp: Array) -> Vector2i: return sp[0])
	var shown: bool = bool(far["shown"]) and digest(voxel, far_tiles).begins_with("%d-" % BuildPieces.count(far["cells"]))
	await h._await_until(func() -> bool: return acks.has(far["seq"]), h._step_timeout() * 2.0)
	var back: bool = acks.get(far["seq"], true) == false and digest(voxel, far_tiles).begins_with("0-")
	var ok: bool = bool(wall["shown"]) and theirs == mine and shown and back and voxel._predict.pending_count() == 0
	return DETAIL % mine if ok else "wall%s-second_%s-shown%d-back%d" % [mine, theirs, int(shown), int(back)]
