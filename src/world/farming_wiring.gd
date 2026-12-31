extends "res://src/core/wiring.gd"
## Farming wiring (Phase 338) — gives `FarmingSlice` the host's own world (where a peer stands, the ground, whose land it
## is, the clock), turns the interact key into a farming intent, tells each farmer how it went through `system_message`,
## sends every peer the spots near it once a second (a changed stage is a changed row) and draws the local ones.

const FarmingSlice := preload("res://src/world/farming_slice.gd")
const FarmingRules := preload("res://src/world/farming_rules.gd")
const FarmingView := preload("res://src/world/farming_view.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")

const VIEW_M := 96.0
const SYNC_SECONDS := 1.0
const SWEEP_SECONDS := 60.0
## Rows in one packet at most; the rest go with the next sync.
const MAX_ROWS := 128
## Refusals that leave a ripe crop unharvestable for now: for `HARVEST_BACKOFF_MS` E goes on to the rod and the food.
const UNHARVESTABLE := ["full", "blocked", "foreign_circle", "newcomer_ground", "not_owner"]
const HARVEST_BACKOFF_MS := 4000
## Metres of height within which a station stands on a spot.
const STATION_Y := 2.0
## Metres ahead of the player the interact key works.
const AHEAD_M := 1.2
## Most the tiles of a spot may differ in height and still be level ground, and the room a crop needs above it.
const LEVEL_M := 0.25
const HEADROOM_M := 1.0

var slice: Node = null
var view: Node3D = null
var _since_sync := 0.0
var _since_sweep := 0.0
var _harvest_refused_ms := -HARVEST_BACKOFF_MS
## Host: peer -> { cell: [y, crop, stage] } that peer holds.
var _sent: Dictionary = {}

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	slice = FarmingSlice.new()
	slice.registry = root._registry
	slice.is_host = not root._is_client
	slice.position_of = self.exact_of
	slice.ground_of = self.ground_at
	slice.land_refusal = self.land_refusal
	slice.occupied = self.occupied_at
	if root._station != null:
		root._station.ground_guard = self.station_refusal
	slice.blocked_for = root._fishing_wiring.cannot_fish
	slice.days = func() -> float: return root._clock.time_days
	root._player._interact.farm_use = self.use_here
	if not root._is_server:
		view = FarmingView.new()
		view.name = "FarmingView"
		slice.add_child(view)
	return slice

func _connect_all() -> void:
	connect_bus(GameBus.farm_resolved, _on_resolved)
	connect_bus(GameBus.crops_synced, _on_synced)
	connect_bus(GameBus.system_message, _on_message)
	connect_bus(GameBus.block_span_edited, _on_span_edited)
	connect_bus(GameBus.ground_tiles_edited, _on_tiles_edited)

## [x, y, z] of a player as 64-bit floats, [] when unknown.
func exact_of(player_id: String) -> Array:
	var here: Dictionary = root._waystone_wiring._waystone_player_pos(player_id)
	return [] if here.is_empty() else _split(here)

static func _split(pos: Dictionary) -> Array:
	var c: Vector2i = pos["chunk"]
	var l: Vector3 = pos["local"]
	return [c.x * WorldPos.CHUNK_METERS + float(l.x), float(l.y), c.y * WorldPos.CHUNK_METERS + float(l.z)]

static func _tiles_of(cell: Vector2i) -> Array:
	var n := maxi(roundi(FarmingRules.spot_metres() / VoxelConsts.TILE_SIZE), 1)
	var out: Array = []
	for i in n:
		for j in n:
			out.append(Vector2i(cell.x * n + i, cell.y * n + j))
	return out

## The surface of a tile's `runs` (bottom to top) nearest `near_y` with room for a crop above it, {} for none.
static func _surface_of(runs: Array, near_y: float) -> Dictionary:
	var best := {}
	for i in runs.size():
		var top := float(runs[i]["top"])
		if i + 1 < runs.size() and float(runs[i + 1]["bottom"]) - top < HEADROOM_M:
			continue
		if best.is_empty() or absf(top - near_y) < absf(float(best["top"]) - near_y):
			best = runs[i]
	return best

## The ground of a spot at the level `near_y`: its material (a placed block's own, else what a dig there would yield)
## and height. {} when the spot is not level (a step or a wall crosses it), has no ground, lies under water, or its
## tiles differ.
func ground_at(cell: Vector2i, near_y: float) -> Dictionary:
	var out := {}
	var low := INF
	var high := -INF
	for t: Vector2i in _tiles_of(cell):
		var top := _surface_of(root._voxel.get_runs_at_tile(t), near_y)
		if top.is_empty():
			return {}
		var y := float(top["top"])
		var material := str(top.get("material", ""))
		if material == "":
			material = str(root._voxel._edit._natural_yield(t, { "bottom": y - VoxelConsts.STEP_HEIGHT, "top": y })["material"])
		low = minf(low, y)
		high = maxf(high, y)
		if out.is_empty():
			out = { "material": material }
		elif str(out["material"]) != material or high - low > LEVEL_M + 0.001:
			return {}
	out["y"] = high   # the bed lies on the highest tile, so none of it is under the ground
	var at := Vector2((cell.x + 0.5) * FarmingRules.spot_metres(), (cell.y + 0.5) * FarmingRules.spot_metres())
	if _under_water(at, low):
		return {}
	out["biome"] = str(root._voxel.shown_biome_at(at))   # the biome whose soil is drawn here, as `_natural_yield` reads
	return out

## Whether water lies over ground of height `y` at `xz` (a riverbed, a lake or the sea).
func _under_water(xz: Vector2, y: float) -> bool:
	if root._terrain == null:
		return false
	var level := Hydrology.level_for(root._terrain, xz.x, xz.y)
	return VehicleRules.water_depth(level, float(root._terrain.get_height_at(xz)), y) > 0.0

## Whose land a spot at height `y` is: the rule a dig there keeps (`VoxelEdit.land_refusal`), and `not_owner` on a block
## of a structure the player may not edit.
func land_refusal(player_id: String, cell: Vector2i, y: float) -> String:
	var why := str(root._voxel._edit.land_refusal(player_id, _tiles_of(cell)))
	if why != "" or root._structures == null:
		return why
	for t: Vector2i in _tiles_of(cell):
		var at := Vector3((t.x + 0.5) * VoxelConsts.TILE_SIZE, y, (t.y + 0.5) * VoxelConsts.TILE_SIZE)
		why = str(root._structures.edit_blocker(player_id, at))
		if why != "":
			return why
	return ""

## Whether something stands on the spot `cell` at the height `y`: a station, or a tree or its stump.
func occupied_at(cell: Vector2i, y: float) -> bool:
	return station_on(cell, y) or (root._tree != null and root._tree.any_position(_stands_on.bind(cell, y)))

static func _stands_on(at: Vector3, cell: Vector2i, y: float) -> bool:
	return absf(at.y - y) <= STATION_Y and FarmingSlice.cell_at(at.x, at.z) == cell

## Whether a station stands on the spot `cell` at the height `y`.
func station_on(cell: Vector2i, y: float) -> bool:
	return root._station != null and root._station.any_position(_stands_on.bind(cell, y))

## The stations' `ground_guard`: none is set down on a tilled spot, where it would bury the crop.
func station_refusal(position: Vector3) -> String:
	if slice == null:
		return ""
	var spot: Dictionary = slice.spot_at(FarmingSlice.cell_at(position.x, position.z))
	return "tilled_ground" if not spot.is_empty() and absf(position.y - float(spot["y"])) <= STATION_Y else ""

func _on_message(key: String, _args: Array, player_id: String) -> void:
	if key.begins_with("farm.refused.") and key.trim_prefix("farm.refused.") in UNHARVESTABLE \
			and (root._is_client or player_id == str(root._registry.local_player_id)):
		_harvest_refused_ms = Time.get_ticks_msec()

## The interact key with nothing else to act on: harvest a ripe crop ahead or underfoot, till with a hoe in the hand,
## plant the seed in the hand. False when there is no farming to do (the key goes on to the rod and the food).
func use_here() -> bool:
	if slice == null or root._player == null or root._inventory == null:
		return false
	var p := _split(root._player.get_world_pos())
	var f: Vector2 = root._player.get_facing() * AHEAD_M
	var ahead := FarmingSlice.cell_at(float(p[0]) + f.x, float(p[2]) + f.y)
	var refused := Time.get_ticks_msec() - _harvest_refused_ms < HARVEST_BACKOFF_MS
	for cell: Vector2i in [ahead, FarmingSlice.cell_at(float(p[0]), float(p[2]))]:
		if not refused and bool(slice.spot_in_reach(cell, float(p[1])).get("ripe", false)):
			return _ask("harvest", cell)
	if str(root._inventory.held_for_work(FarmingRules.till_work())) != "":
		# A hoe on a growing crop asks for the harvest, so the farmer is told it is not ripe.
		return _ask("harvest" if str(slice.spot_in_reach(ahead, float(p[1])).get("crop", "")) != "" else "till", ahead)
	if FarmingRules.crop_of_seed(str(root._inventory.held_item())) != "":
		return _ask("plant", ahead)
	return false

func _ask(action: String, cell: Vector2i) -> bool:
	GameBus.farm_intent.emit(action, { "sx": cell.x, "sz": cell.y }, "")
	return true

func _on_resolved(player_id: String, action: String, reason: String) -> void:
	if root._is_client or player_id == "":
		return
	if reason != "":
		GameBus.system_message.emit("farm.refused." + reason, [], player_id)
		return
	if action != "till":
		# Phase 386 — the pack and the field changed together: a departure before the next autosave saves both.
		root._persistence_wiring.note_handover(player_id)
	if action != "harvest":   # the harvest is a `gathered` line (Phase 372)
		GameBus.system_message.emit("farm.tilled" if action == "till" else "farm.planted", [], player_id)
	root._chest_wiring._push_inventory(player_id)   # the pack changed on the host: send it to a client
	_since_sync = SYNC_SECONDS

func _on_synced(data: Dictionary) -> void:
	if root._is_client and slice != null:
		slice.apply_view(data)
		_since_sync = SYNC_SECONDS

func _on_span_edited(tile: Vector2i, bottom: float, top: float) -> void:
	if slice != null:
		slice.on_ground_edited(tile, VoxelConsts.TILE_SIZE, bottom, top)

## A brush op edits many tiles: each spot under any of them is gone, not only the one at its centre.
func _on_tiles_edited(rows: Array) -> void:
	for row: Array in rows:
		_on_span_edited(row[0], float(row[1]), float(row[2]))

## A regenerated world leaves no field.
func world_regenerated() -> void:
	if slice != null:
		slice.clear_all()

func to_data() -> Dictionary:
	return slice.to_data() if slice != null else {}

func load_record(world: Dictionary) -> void:
	if slice != null:
		slice.from_data(world.get("crops", {}))

func tick(delta: float) -> void:
	if slice == null:
		return
	slice.tick(delta)
	if view != null and root._voxel != null:
		view.set_origin(root._voxel._origin.value)
	_since_sync += delta
	_since_sweep += delta
	if _since_sync < SYNC_SECONDS:
		return
	_since_sync = 0.0
	if _since_sweep >= SWEEP_SECONDS and not root._is_client:
		_since_sweep = 0.0
		slice.sweep()
	if not root._is_client:
		_sync_peers()
	if view != null and root._player != null:
		var p := _split(root._player.get_world_pos())
		view.show_view(slice.view_near(float(p[0]), float(p[2]), VIEW_M), root._voxel._origin.value, Vector2(float(p[0]), float(p[2])))

## Host: send each joined peer what changed in the spots around it since its last packet.
func _sync_peers() -> void:
	var net: Variant = root._networking
	if net == null or not net.is_host():
		return
	var live := {}
	for id: Variant in root._registry.get_online_player_ids():
		var pid := str(id)
		var peer: int = root._registry.get_peer_id(pid)
		if peer <= 1 or pid == str(root._registry.local_player_id):
			continue
		var p := exact_of(pid)
		if p.is_empty():
			continue
		live[peer] = true
		var now: Dictionary = slice.view_near(float(p[0]), float(p[2]), VIEW_M)
		var packet := delta_of(_sent.get(peer, {}), now, not _sent.has(peer), Vector2(float(p[0]), float(p[2])))
		if (packet["set"] as Array).is_empty() and (packet["gone"] as Array).is_empty() and _sent.has(peer):
			continue
		if net._deliver(peer, { "type": "crops", "set": packet["set"], "gone": packet["gone"], "reset": packet["reset"] }):
			_sent[peer] = packet["held"]
	for peer: int in _sent.keys():
		if not live.has(peer):
			_sent.erase(peer)

## Squared metres from the middle of `cell` to `at`, the short way round the world.
static func _metres_sq(cell: Vector2i, at: Vector2) -> float:
	var m := FarmingRules.spot_metres()
	var dx := SeamWrap.delta_f((cell.x + 0.5) * m, at.x, FarmingSlice.lap())
	var dz := (cell.y + 0.5) * m - at.y
	return dx * dx + dz * dz

## What turns the view `held` into `now`, at most MAX_ROWS rows each way, and the view held after it. The spots nearest
## the player at `at` (world metres) go first, so the field someone joins in is there with the first packet.
static func delta_of(held: Dictionary, now: Dictionary, reset: bool, at: Vector2 = Vector2.ZERO) -> Dictionary:
	var after := {} if reset else held.duplicate()
	var added: Array = []
	var gone: Array = []
	for cell: Vector2i in after.keys():
		if not now.has(cell) and gone.size() < MAX_ROWS:
			gone.append([cell.x, cell.y])
			after.erase(cell)
	var due: Array = now.keys().filter(func(cell: Vector2i) -> bool: return after.get(cell) != now[cell])
	if due.size() > MAX_ROWS:
		due.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _metres_sq(a, at) < _metres_sq(b, at))
		due.resize(MAX_ROWS)
	for cell: Vector2i in due:
		added.append([cell.x, cell.y, now[cell][0], now[cell][1], now[cell][2]])
		after[cell] = now[cell]
	return { "set": added, "gone": gone, "reset": reset, "held": after }
