extends RefCounted
## Phase 213 — the playtest bot's tower step helpers (split out of playtest_bot.gd): the creature-spawn audit, the tile and exact-point math, placing and mining a column's top block with the player's own intent, the chest arc and the peak search. `bot` is the PlaytestBot; all state stays on it.

const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const Horizon := preload("res://src/terrain/horizon.gd")
const ChestRules := preload("res://src/world/chest_rules.gd")
const _DigPit := preload("res://src/tests/playtest_dig_pit.gd")

## A constant of the PlaytestBot script (read through the instance: the bot is passed as a Node).
static func _const(bot: Node, name: String) -> Variant:
	return bot.get_script().get_script_constant_map()[name]

## Phase 213 — a creature spawn or respawn the host admitted: counted, and recorded when its spawn point lies inside
## a structure's circle (`StructureSlice.spawn_blocked`), which no wild spawn may.
static func note_spawn(bot: Node, iid: String) -> void:
	if bot._root == null or bot._root._structures == null or bot._root._creature == null:
		return
	var inst: Dictionary = bot._root._creature._instances.get(iid, {})
	var at: Variant = inst.get("spawn_exact", null)
	if not (at is Dictionary):
		return
	var m := WorldPos.CHUNK_METERS
	var xz := Vector2(float(at["chunk"].x) * m + at["local"].x, float(at["chunk"].y) * m + at["local"].z)
	bot._spawns_seen += 1
	if bot._root._structures.spawn_blocked(xz):
		bot._circle_spawns.append("%s at (%.0f, %.0f)" % [str(inst.get("creature_id", iid)), xz.x, xz.y])

## The exact point at the middle of world tile `tile`, `y` metres up, as { chunk, local }.
static func tile_exact(tile: Vector2i, y: float) -> Dictionary:
	var cs := VoxelSlice.CHUNK_SIZE
	var chunk := Vector2i(floori(float(tile.x) / float(cs)), floori(float(tile.y) / float(cs)))
	return { "chunk": chunk, "local": Vector3((float(tile.x - chunk.x * cs) + 0.5) * VoxelSlice.TILE_SIZE, y,
		(float(tile.y - chunk.y * cs) + 0.5) * VoxelSlice.TILE_SIZE) }

static func exact_xyz(exact: Dictionary) -> Vector3:
	var m := WorldPos.CHUNK_METERS
	var l: Vector3 = exact["local"]
	return Vector3(float(exact["chunk"].x) * m + l.x, l.y, float(exact["chunk"].y) * m + l.z)

## The world tile under the ground point `xz`.
static func tile_of(xz: Vector2) -> Vector2i:
	return Vector2i(floori(xz.x / VoxelSlice.TILE_SIZE), floori(xz.y / VoxelSlice.TILE_SIZE))

## The tiles of a tower footprint at `corner`: `side` + 1 columns along x (the last is the higher class's row) by
## `side` along z.
static func tower_tiles(corner: Vector2i, side: int) -> Array:
	var out: Array = []
	for x in side + 1:
		for z in side:
			out.append(corner + Vector2i(x, z))
	return out

## Place `material` on top of `tile`'s column with the player's own intent (a top-face click). "" when the column
## rose by the block, else the host's refusal reason ("not placed" when it gave none).
static func place_top(bot: Node, tile: Vector2i, material: String) -> String:
	var v = bot._root._voxel
	if bot._root._inventory.get_item_count("StoneHammer") < 1:   # Phase 260 — building needs a hammer; a downed body may have lost it
		bot._root._inventory.add_item("StoneHammer", 1)
	_DigPit.hold(bot, "StoneHammer"); var top: float = v.column_top_at_tile(tile)
	var exact := tile_exact(tile, top)
	var before: int = bot._structure_refusals.size()
	GameBus.block_place_requested.emit(exact_xyz(exact), Vector3.UP, "", material, exact)
	if float(v.column_top_at_tile(tile)) > top + 0.001:
		return ""
	for i in range(bot._structure_refusals.size() - 1, before - 1, -1):
		if str(bot._structure_refusals[i]) != "":
			return str(bot._structure_refusals[i])
	return "not placed"

## Slabs of `material` the player can still place: whole items and the broken one (Phase 402: a log is several slabs).
static func slabs_held(bot: Node, material: String) -> int:
	return int(bot._root._inventory.get_item_count(material)) * VoxelDig.slabs_per_item(material) \
		+ int(bot._root._voxel.loose_credit().get(material, 0))

## Items of `material` the pack lacks to place `slabs` of it.
static func items_short(bot: Node, material: String, slabs: int) -> int:
	return ceili(float(maxi(0, slabs - slabs_held(bot, material))) / float(VoxelDig.slabs_per_item(material)))

## Mine the top block of `tile`'s column with the player's own intent. Whether the column went down.
static func mine_top(bot: Node, tile: Vector2i) -> bool:
	var v = bot._root._voxel
	var top: float = v.column_top_at_tile(tile)
	var exact := tile_exact(tile, top)
	_DigPit.slab(v, func(): GameBus.block_mine_requested.emit(exact_xyz(exact), Vector3.UP, "", exact))   # one column only
	return float(v.column_top_at_tile(tile)) < top - 0.001

## Phase 363: mine every footprint column down to `ground`. Only a shovel digs soil, so the bot holds one, a
## fresh one whenever the last wore out, then goes back to the hammer the courses are built with.
## [true, blocks mined], or [false, why].
static func level_footprint(bot: Node, tiles: Array, ground: float) -> Array:
	var v = bot._root._voxel
	var inv: Node = bot._root._inventory
	var pid: String = bot._root._registry.local_player_id
	var mined := 0
	for t: Vector2i in tiles:
		while float(v.column_top_at_tile(t)) > ground + 0.001:
			if inv.held_for_work("dig") == "":
				var worn: int = inv.get_item_count("StoneShovel")   # a stone shovel wears out over a footprint's worth of soil
				if worn > 0:
					inv.drop_item("StoneShovel", worn)
				inv.add_item("StoneShovel", 1)
				_DigPit.hold(bot, "StoneShovel")
				# The hand's rate limit can defer the wish (the dismantle before just held the hammer): wait for it.
				await bot._until(func(): return inv.held_for_work("dig") != "", 3.0)
			if not mine_top(bot, t):
				var ex := tile_exact(t, v.column_top_at_tile(t))
				return [false, "the footprint could not be levelled at %s (refusal %s, held %s, shovels %d)" % [
					str(t), str(v._edit.dig_refusal(pid, exact_xyz(ex), Vector3.UP, ex)), str(inv.held_for_work("dig")), inv.get_item_count("StoneShovel")]]
			mined += 1
		await bot.get_tree().process_frame
	inv.replace_contents({})
	inv.add_item("StoneHammer", 1)
	_DigPit.hold(bot, "StoneHammer")
	await bot._until(func(): return inv.held_for_work(v._edit.build_work()) != "", 3.0)
	return [true, mined]

## Print the tower step's latest note with the step's wall time so far: a slow or hung phase shows in the log.
static func tower_note(bot: Node, notes: Array) -> void:
	print("[Playtest] tower %.1f s: %s" % [float(Time.get_ticks_msec() - bot._tower_started_ms) / 1000.0, str(notes.back())])

## Place a chest beside the body with the player's own intent, open it and set it to clan, then owner-only.
## [id, note], or ["", why] when it failed.
static func place_chest(bot: Node) -> Array:
	bot._root._inventory.add_item(ChestRules.placement_item("chest"), 1)
	var here: Vector3 = bot._player_pos()
	var off := Vector3.ZERO
	for b in 8:
		var d := Vector3(cos(TAU * float(b) / 8.0), 0.0, sin(TAU * float(b) / 8.0)) * 1.5 + Vector3(0.0, -0.4, 0.0)
		if bot._root._station.placement_blocker("chest", bot._root._station.snap_to_grid(here + d), bot._root._registry.local_player_id) == "":
			off = d
			break
	if off == Vector3.ZERO:
		return ["", "no free spot round the body"]
	var placed: int = bot._placed.size()
	var results: int = bot._chest_results.size()
	GameBus.chest_intent.emit("place", { "type": "chest", "ox": off.x, "oy": off.y, "oz": off.z }, "")
	if bot._placed.size() == placed:
		return ["", "placement refused (%s)" % (str(bot._chest_results.back()[1]) if bot._chest_results.size() > results else "no reply")]
	var id := str(bot._placed.back()[0])
	for row: Array in [["use", {}], ["mode", { "mode": "clan" }], ["mode", { "mode": "owner" }], ["close", {}]]:
		var n: int = bot._chest_results.size()
		GameBus.chest_intent.emit(str(row[0]), row[1], "")
		if bot._chest_results.size() == n or str(bot._chest_results.back()[1]) != "":
			return ["", "%s refused (%s)" % [str(row[0]), str(bot._chest_results.back()[1]) if bot._chest_results.size() > n else "no reply"]]
	return [id, "%s placed, set to clan and then owner-only" % id]

## The tallest crest at least TOWER_PEAK_MIN_M high near the strongest massif summits: [height, xz], or [].
static func find_peak(bot: Node) -> Array:
	var seed_v: int = bot._root._terrain.get_world_seed()
	var w := Horizon.default_circumference()
	var t0 := Time.get_ticks_msec()
	for sm in WorldShape.massif_summits(seed_v, w, _const(bot, "FAR_PEAK_CANDIDATES") * 2):
		var hit: Array = TerrainSlice.highest_macro_near(seed_v, sm[1], w, _const(bot, "FAR_PEAK_SUMMIT_RADIUS_M"), _const(bot, "FAR_PEAK_SUMMIT_STEP_M"))
		if float(hit[0]) >= _const(bot, "TOWER_PEAK_MIN_M"):
			return hit
		if Time.get_ticks_msec() - t0 > _const(bot, "COAST_WORK_MS"):
			await bot.get_tree().process_frame
			t0 = Time.get_ticks_msec()
	return []
