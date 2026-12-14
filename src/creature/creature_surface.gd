extends RefCounted
## The ground creatures walk on: a tile's column top from the voxel slice, NAN while its chunk is not built. Owned by
## `CreatureSlice` (`surface_at_tile`), split out of it with the per-tick memo.
##
## Within one AI tick (`begin` .. `end`, from `CreatureAI._process`) a tile is read once: a walking creature asked for
## its own tile three times a frame (its walk, the step's ground snap, a shove), each a chunk-key string and a column
## read. Nothing in the tick changes the ground; a block change clears the memo all the same.
##
## Phase 324 — `ground_at` is the height a creature's body stands at: the DRAWN surface at its exact position
## (`GroundPatch`, the smooth mesher's own triangles), not the column top at the tile's centre, which on a slope is
## below the drawn ground over half the tile (boars attacking from inside a hill). It is the one ground read of the
## spawn, wander, chase, attack and knockback paths (they all place a body through `set_instance_pos` or `_spawn`).
## A block of tiles' triangles is kept until an edit or a rebuild of a chunk its patch reads moves that chunk's revision.
## The path's step checks keep the column tops (`at`): walkability is a property of tiles.

const GroundPatch := preload("res://src/terrain/ground_patch.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")

## How far (m) a body may sit below the drawn surface before it counts as sunk (`sunk_instances`, the suite).
const SINK_TOLERANCE := 0.05
## Blocks of drawn ground kept (`GroundPatch.BLOCK`² tiles, 4 m × 4 m, each; tens of KB): 16 chunks' worth of ground.
## Past it the least recently used quarter is dropped, never the whole table.
const BLOCK_CACHE_MAX := 1024
## Tiles from an edit whose creatures are stood again on the edited ground (a patch reads PAD + 1 tiles out).
const EDIT_REACH := 3

var _s: Node
var _memo: Dictionary = {}
var _on := false
## block → `GroundPatch.block_ground` with its `stamp` (see `_block`, `_stamp`), least recently used first.
var _blocks: Dictionary = {}
## Within an AI tick, block → its stamp, so a walker's every step does not re-read the chunk revisions.
var _stamps: Dictionary = {}

func _init(slice: Node) -> void:
	_s = slice
	GameBus.block_changed.connect(_on_block_changed)

func begin() -> void:
	_memo.clear()
	_stamps.clear()
	_on = true

func end() -> void:
	_on = false
	_memo.clear()
	_stamps.clear()

func at(tile: Vector2i) -> float:
	if _s.voxel_slice == null:
		return NAN
	if not _on:
		return _read(tile)
	var hit: Variant = _memo.get(tile)
	if hit != null:
		return hit
	var v := _read(tile)
	_memo[tile] = v
	return v

## The height a body stands at, at the exact `{chunk, local}` position: the drawn surface there, or the top of a
## placed block that stands above it (blocks are drawn square). NAN while the tile's chunk is not built. A voxel
## stand-in without runs (the suite's fakes) answers the column top.
func ground_at(pos: Dictionary) -> float:
	var tile: Vector2i = _s.tile_of_pos(pos)
	var top := at(tile)
	if is_nan(top) or not _s.voxel_slice.has_method("get_runs_at_tile"):
		return top
	var ts: float = _s._tile_size()
	var cs: int = _s._chunk_size()
	var chunk: Vector2i = pos["chunk"]
	var local: Vector3 = pos["local"]
	var frac := Vector2(local.x - float(tile.x - chunk.x * cs) * ts, local.z - float(tile.y - chunk.y * cs) * ts)
	var ground := _block(GroundPatch.block_of(tile))
	var k := GroundPatch.index_in_block(tile)
	var h := GroundPatch.height_on((ground["tris"] as Array)[k], frac)
	if is_nan(h) or ((ground["placed"] as PackedByteArray)[k] == 1 and top > h):
		return top
	return h

## A spawn's ground at `exact` (`world` its scene metres): `ground_at`, or the generator's height while there is
## no voxel ground to read (an unwired slice, or a chunk not built yet); NAN when neither answers.
func spawn_ground(exact: Dictionary, world: Vector3) -> float:
	var g := ground_at(exact) if _s.voxel_slice != null else NAN
	var terrain: Node = _s.terrain_slice
	if is_nan(g) and terrain != null and terrain.has_method("get_height_at"):
		g = float(terrain.get_height_at(Vector2(world.x, world.z)))
	return g

## A block's drawn ground (`GroundPatch.block_ground`), from the cache while no chunk its patch reads has been
## edited or rebuilt.
func _block(block: Vector2i) -> Dictionary:
	var stamp: PackedInt64Array
	var memo: Variant = _stamps.get(block) if _on else null
	if memo != null:
		stamp = memo
	else:
		stamp = _stamp(block)
		if _on:
			_stamps[block] = stamp
	var hit: Variant = _blocks.get(block)
	if hit != null and (hit["stamp"] as PackedInt64Array) == stamp:
		_blocks.erase(block)   # most recently used last
		_blocks[block] = hit
		return hit
	if _blocks.size() >= BLOCK_CACHE_MAX:
		var old: Array = _blocks.keys().slice(0, BLOCK_CACHE_MAX >> 2)
		for k in old:
			_blocks.erase(k)
	var ground := GroundPatch.block_ground(_s.voxel_slice.get_runs_at_tile, block)
	ground["stamp"] = stamp
	_blocks[block] = ground
	return ground

## The edit and build revisions of every chunk the block's patch reads (the block's chunk and the ones within
## PAD + 1 tiles of it).
func _stamp(block: Vector2i) -> PackedInt64Array:
	var out := PackedInt64Array()
	var v: Node = _s.voxel_slice
	if not v.has_method("edit_revision"):
		return out
	var cs: int = _s._chunk_size()
	var reach := 1 + GroundPatch.VoxelSmooth.PAD
	var t0 := block * GroundPatch.BLOCK - Vector2i(reach, reach)
	var t1 := block * GroundPatch.BLOCK + Vector2i(GroundPatch.BLOCK - 1 + reach, GroundPatch.BLOCK - 1 + reach)
	for cz in range(floori(float(t0.y) / cs), floori(float(t1.y) / cs) + 1):
		for cx in range(floori(float(t0.x) / cs), floori(float(t1.x) / cs) + 1):
			out.append(int(v.edit_revision(Vector2i(cx, cz))))
			out.append(int(v.chunk_revision(Vector2i(cx, cz))))
	return out

## Live instances whose body is more than `tolerance` below the drawn ground: `[{id, creature, tile, body, ground}]`.
func sunk_instances(tolerance: float = SINK_TOLERANCE) -> Array:
	var out: Array = []
	if _s.voxel_slice == null:
		return out
	for iid in _s._instances:
		var inst: Dictionary = _s._instances[iid]
		if str(inst["state"]) == "dead":
			continue
		var g := ground_at(inst["pos"])
		var body: float = float((inst["pos"]["local"] as Vector3).y) - float(_s.hover_of(iid))
		if not is_nan(g) and body < g - tolerance:
			out.append({ "id": iid, "creature": str(inst["creature_id"]), "tile": _s.tile_of_pos(inst["pos"]),
				"body": body, "ground": g })
	return out

## Print each sunk instance (`sunk_instances`) with its creature, tile and both heights; returns how many there were.
func log_sunk(tolerance: float = SINK_TOLERANCE) -> int:
	var sunk := sunk_instances(tolerance)
	for e in sunk:
		print("[Creature] %s (%s) at tile %s is below the drawn ground: body %.2f m, ground %.2f m" % [e["id"], e["creature"], e["tile"], e["body"], e["ground"]])
	return sunk.size()

## Stand the live creatures indexed under `chunk` on its ground again: a creature spawned before the chunk was built
## (the join prespawn) took the generator's height, and an idle one would keep it.
func restand_chunk(chunk: Vector2i) -> void:
	if _s.voxel_slice == null:
		return
	for iid in (_s._by_chunk.get(chunk, []) as Array).duplicate():
		if _s._instances.has(iid) and str(_s._instances[iid]["state"]) != "dead":
			_s.set_instance_pos(iid, _s._instances[iid]["pos"])

func _on_block_changed(_action: String, position: Vector3, _normal: Vector3, _material: String) -> void:
	_memo.clear()
	_stamps.clear()
	# The host stands the creatures near the edit on the new ground (a mined pit, a placed block); a client is told.
	if not _s.is_authoritative or _s.voxel_slice == null:
		return
	var ts: float = _s._tile_size()
	var edit := Vector2i(floori(position.x / ts), floori(position.z / ts))
	var lap: int = _s.lap_tiles()
	for iid in _s._instances.keys():
		var inst: Dictionary = _s._instances[iid]
		if str(inst["state"]) == "dead":
			continue
		var t: Vector2i = _s.tile_of_pos(inst["pos"])
		var dx := SeamWrap.delta(t.x, edit.x, lap) if lap > 0 else t.x - edit.x   # an edit across the world seam too
		if maxi(absi(dx), absi(t.y - edit.y)) <= EDIT_REACH:
			_s.set_instance_pos(iid, inst["pos"])

func _read(tile: Vector2i) -> float:
	if _s.chunk_built.is_valid():
		var cs: int = _s._chunk_size()
		var chunk := Vector2i(floori(float(tile.x) / float(cs)), floori(float(tile.y) / float(cs)))
		if not bool(_s.chunk_built.call(chunk)):
			return NAN
	var ts: float = _s._tile_size()
	return float(_s.voxel_slice.get_voxel_height_at(Vector2((float(tile.x) + 0.5) * ts, (float(tile.y) + 0.5) * ts)))
