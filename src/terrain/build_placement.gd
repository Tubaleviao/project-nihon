extends RefCounted
## Build placement (Phase 402) — the one place a block or a piece (`BuildPieces`) is judged and put down. `place_refusal`
## answers for the ghost and for the host alike, so the two cannot disagree about a rule; `VoxelEdit.place_block` and
## `place_piece` ask it before anything is spent, and `_commit` is all or nothing.
##
## An ANSWER is `{ reason, cells, material, tile, k, plan, player_id }`: `reason` "" when it may be placed, else the
## `structure.refused.<reason>` code, and `cells` the spans it fills, `[[tile, bottom slab, slabs], ...]`, also when it
## is refused (the ghost draws them red).
##
## The wire: a client's intent names a piece, an anchor and a rotation (`block_edit_intent` "piece", `material`
## "<piece>|<rotation>"), never cells or a material: the material is the block the player's selected hotbar box holds,
## by the host's own record (`selected_block`). The host's answer is one `block_changed` "piece" whose `material` is
## "<material>|x,z|dx,dz,k,n;..." (the anchor's tile and its spans, bounded and checked by `decode`), so every peer holds the host's cells.
## A client holds no structure index: its answer leaves out whose land it is (but for the clan circles the host sent,
## `circle_guard`) and what the material can hold up. The host's refusal then rolls the prediction back.

const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const EditRemesh := preload("res://src/terrain/edit_remesh.gd")

const ACTION := "piece"
const TILE := VoxelConsts.TILE_SIZE
const STEP := VoxelConsts.STEP_HEIGHT
## Tiles a wire span may lie from its anchor.
const MAX_OFFSET := 8
## Players whose last piece time is remembered.
const MAX_TIMES := 512

var s: Node         # the VoxelSlice
var e: RefCounted   # the VoxelEdit
## Host: `(player_id) -> String` the block a player's selected hotbar box holds (`HeldItemWiring.block_of`). Unset, or for
## this machine's own player: the slice's `_place_material`.
var selected_block: Callable = Callable()
## Client: `(player_id, position) -> String` "foreign_circle" or "" (`StructureWiring.view_blocker`).
var circle_guard: Callable = Callable()
var clock_msec: Callable = func() -> int: return Time.get_ticks_msec()
var _last_ms: Dictionary = {}

func _init(slice: Node, edit: RefCounted) -> void:
	s = slice
	e = edit

# --- the answer -----------------------------------------------------------------------------

## The block `player_id` builds with ("" for none selected).
func material_of(player_id: String) -> String:
	if s._is_remote_actor(player_id):
		return str(selected_block.call(player_id)) if selected_block.is_valid() else ""
	return s._place_material

## The answer for one slab of `material` against the aimed face: today's block.
func block_answer(world_pos: Vector3, normal: Vector3, material: String, player_id: String, exact: Dictionary = {}) -> Dictionary:
	var probe: Dictionary = s._resolve_edit_tile("place", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	var runs: Array = s.get_runs_at_tile(tile)
	var span: Dictionary = s._place_span(runs, world_pos, normal)
	var k := 0
	if not span.is_empty():
		k = BuildPieces.steps_of(float(span["bottom"]))
	else:   # refused below, for the solid cell or the ceiling: the cell the face names
		k = BuildPieces.steps_of(world_pos.y) if normal.y > 0.5 else BuildPieces.cell_of(world_pos.y)
	return _answer(player_id, material, tile, k, [[tile, k, 1]], "", normal)

## The answer for piece `id` turned `rotation` with its anchor at `tile`, `k` slabs up.
func piece_answer(id: String, tile: Vector2i, k: int, rotation: int, material: String, player_id: String) -> Dictionary:
	var p := BuildPieces.piece(id)
	if p.is_empty():
		return { "reason": "unknown_piece", "cells": [], "material": material, "player_id": player_id }
	if rotation < 0 or rotation > 3:
		return { "reason": "bad_rotation", "cells": [], "material": material, "player_id": player_id }
	var got := BuildPieces.spans(p, tile, k, rotation, s.get_runs_at_tile)
	return _answer(player_id, material, tile, k, got["spans"], _shape_refusal(p, got), Vector3.UP)

## What is wrong with where the piece lies, whoever builds it: uneven ground, nothing to hold on to, or a roof laid
## flat on the ground.
func _shape_refusal(p: Dictionary, got: Dictionary) -> String:
	if str(got["reason"]) != "":
		return str(got["reason"])
	var held := false
	var hung := false
	var on_built := false
	var own := {}
	for sp: Array in got["spans"]:
		own[sp[0]] = sp
	for sp: Array in got["spans"]:
		var below := _run_at(sp[0], int(sp[1]) - 1)
		if not below.is_empty():
			held = true
			on_built = on_built or str(below.get("material", "")) != ""
			continue
		hung = true
		if not _run_at(sp[0], int(sp[1]) + int(sp[2])).is_empty():
			held = true
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if not own.has((sp[0] as Vector2i) + d) and not _run_at((sp[0] as Vector2i) + d, int(sp[1])).is_empty():
				held = true
	if not held:
		return "floating"
	return "roof_needs_wall" if str(p.get("kind", "")) == "roof" and not hung and not on_built else ""

## The run holding slab `k` of `tile`, or {}.
func _run_at(tile: Vector2i, k: int) -> Dictionary:
	var y := (float(k) + 0.5) * STEP
	for run: Dictionary in s.get_runs_at_tile(tile):
		if y > float(run["bottom"]) and y < float(run["top"]):
			return run
	return {}

func _answer(player_id: String, material: String, tile: Vector2i, k: int, cells: Array, shape: String, normal: Vector3) -> Dictionary:
	var out := { "reason": "", "cells": cells, "material": material, "tile": tile, "k": k, "plan": {}, "player_id": player_id }
	out["reason"] = place_refusal(player_id, material, cells, shape, normal, out)
	return out

## Why `player_id` may not fill `cells` with `material` ("" when they may). Pure: nothing is spent, stored or sent.
## `shape` is what the piece's own geometry already refused. `out` takes the structure plan the commit follows.
func place_refusal(player_id: String, material: String, cells: Array, shape: String, normal: Vector3, out: Dictionary = {}) -> String:
	if material == "" or not GameData.MATERIALS.has(material):
		return "no_block_selected"
	var inventory: Node = s.inventory_for(player_id)
	# Phase 260 — a builder holds an item that can do the fabric's build work (a hammer) to place a block; a station
	# (a bench) is placed through the station path and needs none. Holding it does not wear it. (Phase 296: by work.)
	var needed: String = e.build_work()
	if needed != "" and inventory != null and inventory.has_method("held_for_work") and str(inventory.held_for_work(needed)) == "":
		return "%s_required" % needed
	if cells.is_empty() or BuildPieces.count(cells) > BuildPieces.max_cells():
		return "unknown_piece"
	var ceiling: float = s.build_ceiling()
	for sp: Array in cells:
		if float(int(sp[1]) + int(sp[2])) * STEP > ceiling:
			return "build_ceiling"
	for sp: Array in cells:
		if _solid_in(sp[0], float(sp[1]) * STEP, float(int(sp[1]) + int(sp[2])) * STEP):
			return "cell_solid"
	var seeded: bool = s.terrain_slice != null and s.terrain_slice.has_method("get_world_seed")
	for sp: Array in cells:
		var xz := _xz(sp[0])
		if TerrainSlice.in_closed_site(xz):   # Phase 238
			return "closed_site"
		# Phase 261 — nothing is built on a newcomer ground's centre, so a spawn is never walled in.
		if seeded and NewcomerGrounds.in_claim_zone(int(s.terrain_slice.get_world_seed()), xz.x, xz.y):
			return "newcomer_ground"
	if shape != "":
		return shape
	# Phase 205/206/212 — whose structures and land these are, and what the material can hold up.
	if s.structures != null:
		var plan: Dictionary = _plan(player_id, material, cells, normal)
		out["plan"] = plan
		if str(plan["verdict"]) == "refused":
			out["player_id"] = str(plan.get("player_id", player_id))
			return str(plan["reason"])
	elif circle_guard.is_valid():
		for sp: Array in cells:
			var why := str(circle_guard.call(player_id, Vector3(_xz(sp[0]).x, float(sp[1]) * STEP, _xz(sp[0]).y)))
			if why != "":
				return why
	if inventory != null and inventory.has_method("drop_item") and inventory.has_method("get_item_count") \
			and placeable(player_id, inventory, material) < BuildPieces.count(cells):
		return "not_enough_blocks"
	return ""

func _solid_in(tile: Vector2i, bottom: float, top: float) -> bool:
	for run: Dictionary in s.get_runs_at_tile(tile):
		if float(run["bottom"]) < top - 0.000001 and float(run["top"]) > bottom + 0.000001:
			return true
	return false

static func _xz(tile: Vector2i) -> Vector2:
	return Vector2((float(tile.x) + 0.5) * TILE, (float(tile.y) + 0.5) * TILE)

## The structure index's plan. One slab is judged against the face it is aimed at (`plan_place`), a piece as a whole.
func _plan(player_id: String, material: String, cells: Array, normal: Vector3) -> Dictionary:
	var list: Array = []
	for sp: Array in cells:
		var runs: Array = s.get_runs_at_tile(sp[0])
		for i in int(sp[2]):
			var bottom := float(int(sp[1]) + i) * STEP
			# Phase 212 — whether the host's own column is solid right under the block: what holds it up is read from
			# the world and the index, never from the message.
			var supported: bool = i == 0 and s.VoxelRuns.runs_cover_y(runs, bottom - STEP * 0.5)
			var ground: int = e._unindexed_ground_mm(sp[0], runs, bottom) if i == 0 else 1 << 40
			list.append({ "tile": sp[0], "bottom": bottom, "supported": supported, "ground_mm": ground })
	if list.size() > 1:
		return s.structures.plan_piece(player_id, list, material)
	var c: Dictionary = list[0]
	return s.structures.plan_place(player_id, c["tile"], c["bottom"], normal, material, c["supported"], c["ground_mm"])

## The slabs of `material` a player can place: the pack's items, the slabs left of a broken one, less the ones a client
## has predicted and the host not yet answered.
func placeable(player_id: String, inventory: Node, material: String) -> int:
	var n := int(inventory.get_item_count(material)) * VoxelDig.slabs_per_item(material)
	n += int(e._dig.loose_credit(player_id).get(material, 0))
	return n if s.is_authoritative else n - int(s._predict.pending_places(material))

## Whole items `slabs` slabs of `material` stand for, the last one broken into (what the HUD names as the cost).
static func items_for(material: String, slabs: int) -> int:
	return ceili(float(slabs) / float(VoxelDig.slabs_per_item(material)) - 0.0001)

# --- placing --------------------------------------------------------------------------------

func place_block(world_pos: Vector3, normal: Vector3, material: String, player_id: String, exact: Dictionary) -> bool:
	# `_place_material` is THIS machine's selection, so only the local actor may fall back
	# to it: a remote actor that named no material (a client with nothing selected) must
	# not place whatever the host happens to have selected.
	var chosen: String = material if material != "" or s._is_remote_actor(player_id) else s._place_material
	var ans := block_answer(world_pos, normal, chosen, player_id, exact)
	return _commit(ans, func() -> void: GameBus.block_changed.emit("place", world_pos, normal, chosen))

## Host: put piece `id` down for `player_id`, whole or not at all.
func place_piece(id: String, tile: Vector2i, k: int, rotation: int, player_id: String) -> bool:
	var ans := piece_answer(id, tile, k, rotation, material_of(player_id), player_id)
	return _commit(ans, func() -> void:
		GameBus.block_changed.emit(ACTION, anchor_pos(tile, k), Vector3.UP, encode(str(ans["material"]), tile, ans["cells"]))
		GameBus.piece_placed.emit(id, player_id))

## Pay for the answer's cells and put them down, or tell the builder why not (Phase 206: a keyed line, never a block that
## silently fails to appear) and change nothing.
func _commit(ans: Dictionary, announce: Callable) -> bool:
	var player_id := str(ans["player_id"])
	if str(ans["reason"]) != "":
		return _refuse(player_id, str(ans["reason"]))
	var chosen := str(ans["material"])
	var cells: Array = ans["cells"]
	var slabs := BuildPieces.count(cells)
	var inventory: Node = s.inventory_for(player_id)
	if inventory != null and inventory.has_method("drop_item"):
		var dig: RefCounted = e._dig
		var cost: Dictionary = dig.place_cost(player_id, chosen, slabs)   # Phase 370: a slab costs its share of an item
		var need := int(cost["need"])
		# The rest of the item is credited before it leaves the pack, so its hotbar box stays.
		var before: Dictionary = dig._remainders_of(player_id)
		dig.keep_remainder(player_id, chosen, float(cost["remainder"]))
		if need > 0 and not inventory.drop_item(chosen, need):
			dig._store_remainders(player_id, before)
			return _refuse(player_id, "not_enough_blocks")
	var level: int = e._edit_level(player_id)
	_add(chosen, cells, level, true)
	if s.structures != null:
		if cells.size() == 1 and slabs == 1:
			s.structures.commit_place(ans["plan"])
		else:
			s.structures.commit_piece(ans["plan"])
	s._push_inventory(player_id)
	if s.is_authoritative:
		WorkSkills.grant(s.player_registry, str((ans["plan"] as Dictionary).get("player_id", player_id)), WorkSkills.row("build"), slabs)   # Phase 207
	for sp: Array in cells:
		var bottom := float(sp[1]) * STEP
		var top := float(int(sp[1]) + int(sp[2])) * STEP
		GameBus.block_edit_resolved.emit(sp[0], top)
		GameBus.block_span_edited.emit(sp[0], bottom, top)   # #913 review
	var first: Array = cells[0]
	var first_top := float(int(first[1]) + int(first[2])) * STEP
	GameBus.block_placed.emit(chosen, Vector3(_xz(first[0]).x, first_top, _xz(first[0]).y))
	GameBus.block_edit_span.emit(first[0], float(first[1]) * STEP, first_top)
	announce.call()
	return true

func _refuse(player_id: String, reason: String) -> bool:
	GameBus.structure_resolved.emit(player_id, "place", false, reason)
	return false

## Append the spans to their columns' logs and remesh each chunk they touch once.
func _add(material: String, cells: Array, level: int, commit: bool) -> void:
	var chunks: Dictionary = {}
	var own: Vector2i = s._tile_to_chunk(cells[0][0])
	for sp: Array in cells:
		var tile: Vector2i = sp[0]
		s._append_edit(tile, { "op": "add", "bottom": float(sp[1]) * STEP, "top": float(int(sp[1]) + int(sp[2])) * STEP, "material": material })
		if commit:
			s._mark_dirty(tile)
			s._settle_note(tile)
		for c in s._touched_chunks(tile):
			chunks[c] = true
	if cells.size() == 1:
		s._rebuild_chunk_at_tile(cells[0][0], level)   # Phase 263: ahead of streaming
		return
	for c in chunks:
		s._rebuild_chunk(c, level if c == own else mini(level, EditRemesh.NEIGHBOUR))

# --- the piece intent -----------------------------------------------------------------------

## The anchor as a world point: the middle of its tile, at the piece's bottom.
static func anchor_pos(tile: Vector2i, k: int) -> Vector3:
	return Vector3(_xz(tile).x, float(k) * STEP, _xz(tile).y)

## The anchor as an exact `{ chunk, local }` position, which the wire carries at any distance from the origin.
static func anchor_exact(tile: Vector2i, k: int) -> Dictionary:
	var size := VoxelConsts.CHUNK_SIZE
	var chunk := Vector2i(floori(float(tile.x) / size), floori(float(tile.y) / size))
	return { "chunk": chunk, "local": Vector3((float(tile.x - chunk.x * size) + 0.5) * TILE, float(k) * STEP, (float(tile.y - chunk.y * size) + 0.5) * TILE) }

## The player's click on the ghost: applied here on the host, predicted and sent on a client.
func on_piece_requested(id: String, rotation: int, position: Vector3, player_id: String, exact: Dictionary) -> void:
	var tile: Vector2i = s._resolve_edit_tile(ACTION, position, Vector3.UP, exact)["tile"]
	var k := BuildPieces.steps_of(position.y)
	if not s.is_authoritative:
		var seq: int = s._predict.predict(ACTION, position, Vector3.UP, "%s|%d" % [id, rotation], exact)
		GameBus.block_edit_intent.emit(ACTION, position, Vector3.UP, "%s|%d" % [id, rotation], exact, seq)
		return
	var now := int(clock_msec.call())
	if now - int(_last_ms.get(player_id, -(1 << 40))) < BuildPieces.min_gap_ms():
		_refuse(player_id, "rate_limited")
		GameBus.block_place_resolved.emit(player_id, false)
		return
	if _last_ms.size() >= MAX_TIMES and not _last_ms.has(player_id):
		_last_ms.clear()
	_last_ms[player_id] = now
	GameBus.block_place_resolved.emit(player_id, place_piece(id, tile, k, rotation, player_id))

## An intent's "<piece>|<rotation>" as `[id, rotation]`, or [] for anything that names no piece and quarter turn.
static func parse_intent(text: String) -> Array:
	var parts := text.split("|")
	if parts.size() != 2 or text.length() > 40 or not parts[1].is_valid_int() or BuildPieces.piece(parts[0]).is_empty():
		return []
	var rotation := int(parts[1])
	return [parts[0], rotation] if rotation >= 0 and rotation <= 3 else []

# --- the host's answer on a peer ----------------------------------------------------------------

static func encode(material: String, tile: Vector2i, cells: Array) -> String:
	var parts: Array = []
	for sp: Array in cells:
		var t: Vector2i = sp[0]
		parts.append("%d,%d,%d,%d" % [t.x - tile.x, t.y - tile.y, int(sp[1]), int(sp[2])])
	return "%s|%d,%d|%s" % [material, tile.x, tile.y, ";".join(parts)]

## `{ material, tile, cells }` of an encoded piece, or {} when it is malformed or over a bound.
static func decode(text: String) -> Dictionary:
	var head := text.split("|")
	if head.size() != 3 or not GameData.MATERIALS.has(head[0]):
		return {}
	var at := head[1].split(",")
	if at.size() != 2 or head[1].length() > 24 or not at[0].is_valid_int() or not at[1].is_valid_int():
		return {}
	var tile := Vector2i(int(at[0]), int(at[1]))
	var cells: Array = []
	var total := 0
	for part in head[2].split(";"):
		var v := part.split(",")
		if v.size() != 4 or cells.size() >= BuildPieces.max_cells():
			return {}
		for x in v:
			if x.length() > 8 or not x.is_valid_int():
				return {}
		var off := Vector2i(int(v[0]), int(v[1]))
		var n := int(v[3])
		total += maxi(n, 0)
		if maxi(absi(off.x), absi(off.y)) > MAX_OFFSET or n < 1 or total > BuildPieces.max_cells() \
				or not VoxelConsts.edit_height_ok(float(v[2]) * STEP) or not VoxelConsts.edit_height_ok(float(int(v[2]) + n) * STEP):
			return {}
		cells.append([tile + off, int(v[2]), n])
	return { "material": head[0], "tile": tile, "cells": cells }

## A peer applying the host's `piece` change; `{ applied, tile, new_h, pos, material }` like `VoxelEdit._apply_edit`.
func apply_wire(position: Vector3, text: String, level: int) -> Dictionary:
	var w := decode(text)
	if w.is_empty() or _xz(w["tile"]).distance_to(Vector2(position.x, position.z)) > 1.0 + (absf(position.x) + absf(position.z)) * 2.4e-7:
		return { "applied": false }
	_add(w["material"], w["cells"], level, false)
	var span := span_of(w["cells"])
	return { "applied": true, "tile": span["tile"], "new_h": s.column_top_at_tile(span["tile"]), "pos": position, "material": w["material"] }

## For `EditPrediction`: the tiles a host piece writes, and its first span ({} when malformed).
func wire_watch(text: String) -> Array:
	var w := decode(text)
	return [] if w.is_empty() else keys_of(w["cells"])

func wire_span(text: String) -> Dictionary:
	var w := decode(text)
	return {} if w.is_empty() else span_of(w["cells"])

static func span_of(cells: Array) -> Dictionary:
	var first: Array = cells[0]
	return { "tile": first[0], "bottom": float(first[1]) * STEP, "top": float(int(first[1]) + int(first[2])) * STEP }

func keys_of(cells: Array) -> Array:
	return cells.map(func(sp: Array) -> String: return s._tile_key(sp[0]))
