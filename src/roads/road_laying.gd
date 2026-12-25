extends RefCounted
## Phase 235 — laying a road: the host's plan and execution of the shovel's `pave` work, and the apply every peer
## shares (`apply_wire`, from the host's `block_changed` with action `pave`).
##
## A road tile is the ground's top voxel layer (one `STEP_HEIGHT`) made of a road material: the host removes the layer
## and adds the same span as the material, so the column keeps its height. Trust: a client names only the aim; the host
## recomputes everything from its own runs, pack and tool. It must hold a tool that can do the `pave` work, the aimed
## column's top run must be natural ground (not a floor under a roof, not a placed block, not already a road: a road
## is dug up before it is re-laid), and the tile may not be in a closed site, a newcomer ground's claim zone or beside a
## structure the actor may not edit (`StructureSlice.plan_place`, Phase 205). The pack pays one item of the best road
## material it holds; the tile grants the surface's Building xp. Nothing is spent on a refusal.
##
## One hold lays one tile, timed `layingSeconds` of the surface that would be laid. The wire is one `block_changed`
## ("pave", the tile's point, up, the material).

const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const EditRemesh := preload("res://src/terrain/edit_remesh.gd")
const I18n := preload("res://src/core/i18n.gd")

## How far (m) the aimed point may sit from the column's top run: a slope inside the tile, never another surface.
const AIM_TOLERANCE := 2.0
## The notice key of a pave refused on a closed continent site (Phase 238); the text is in locale/ui.csv.
const CLOSED_SITE_KEY := "road.closed_site"

var s: Node   # the VoxelSlice
var e: RefCounted   # its VoxelEdit

func _init(slice: Node, edit: RefCounted) -> void:
	s = slice
	e = edit

## The fabric work a tool needs to lay a road.
static func work() -> String:
	var r: Resource = GameData.WORLD_SYSTEMS.get("Roads", null)
	var v: Variant = r.get("work") if r != null else null
	return str(v) if v != null else RoadRules.OP

## The road material the pack would spend: the best surface it holds, or "".
static func material_to_lay(inventory: Node) -> String:
	if inventory == null or not inventory.has_method("get_item_count"):
		return ""
	for m in RoadRules.materials_best_first():
		if int(inventory.get_item_count(str(m))) > 0:
			return str(m)
	return ""

func _notice(player_id: String, key: String, args: Array = []) -> void:
	if key != "":
		GameBus.system_message.emit(key, args, player_id)

## The span a road would take: `{ tile, xz, bottom, top }` when `position`'s column has natural ground on top and the
## aim is a top face, else `{}`.
func span_at(position: Vector3, normal: Vector3, exact: Dictionary = {}) -> Dictionary:
	if normal.y <= 0.5:
		return {}
	var probe: Dictionary = s._resolve_edit_tile("place", position, normal, exact)
	var tile: Vector2i = probe["tile"]
	var runs: Array = s.get_runs_at_tile(tile)
	if runs.is_empty():
		return {}
	var top_run: Dictionary = runs[-1]
	if str(top_run.get("material", "")) != "":
		return {}   # a placed block (a floor, a roof, another road): never repaved
	var top := float(top_run["top"])
	# The aim must be on this surface, not on a floor under a ledge or an arch whose top run is far above it.
	if absf(position.y - top) > AIM_TOLERANCE:
		return {}
	var bottom: float = top - s.STEP_HEIGHT
	if bottom < float(top_run["bottom"]) - 0.000001 or bottom < s.BEDROCK_DEPTH:
		return {}
	return { "tile": tile, "xz": probe["xz"], "bottom": bottom, "top": top }

## Host: every check short of spending. `{ span, material, plan }` (the structure plan `lay` commits), or `{}`
## after telling `player_id` why (a keyed notice).
func plan(position: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> Dictionary:
	var inventory: Node = e.inventory_for(player_id)
	if inventory == null or not inventory.has_method("held_for_work") or str(inventory.held_for_work(work())) == "":
		_notice(player_id, RoadRules.key("needsShovel"))
		return {}
	var span := span_at(position, normal, exact)
	if span.is_empty():
		_notice(player_id, RoadRules.key("notGround"))
		return {}
	var xz: Vector2 = span["xz"]
	if TerrainSlice.in_closed_site(xz):
		_notice(player_id, CLOSED_SITE_KEY)
		return {}
	if s.terrain_slice != null and s.terrain_slice.has_method("get_world_seed") \
			and NewcomerGrounds.in_claim_zone(int(s.terrain_slice.get_world_seed()), xz.x, xz.y):
		GameBus.structure_resolved.emit(player_id, "pave", false, "newcomer_ground")
		return {}
	var material := material_to_lay(inventory)
	if material == "":
		_notice(player_id, RoadRules.key("noItem"))
		return {}
	var sp: Dictionary = {}
	if s.structures != null:
		# Phase 205: laid like a block on the ground, so a stranger's structure, buffer or circle refuses it.
		sp = s.structures.plan_place(player_id, span["tile"], float(span["bottom"]), Vector3.UP, material, true)
		if str(sp["verdict"]) == "refused":
			GameBus.structure_resolved.emit(str(sp.get("player_id", player_id)), "pave", false, str(sp["reason"]))
			return {}
	return { "span": span, "material": material, "structure": sp }

## The hold the host times for a pave at the aim: `{ material, key, seconds, plan }`, or `{}` when it would be refused.
func work_target(position: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> Dictionary:
	var p := plan(position, normal, player_id, exact)
	if p.is_empty():
		return {}
	var tile: Vector2i = p["span"]["tile"]
	var material: String = p["material"]
	var key := "road:%d,%d" % [tile.x, tile.y]
	var seconds := float(RoadRules.row_for_material(material).get("layingSeconds", 1.0))
	return { "material": material, "key": key, "seconds": seconds, "plan": key + "|" + material }

## Host: lay the road at the aim for `player_id`. True when a tile was laid.
func lay(position: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> bool:
	var p := plan(position, normal, player_id, exact)
	if p.is_empty():
		return false
	var span: Dictionary = p["span"]
	var material: String = p["material"]
	var inventory: Node = e.inventory_for(player_id)
	if not inventory.has_method("drop_item") or not inventory.drop_item(material, 1):
		return false
	var tile: Vector2i = span["tile"]
	_write(tile, float(span["bottom"]), float(span["top"]), material, e._edit_level(player_id))
	if s.structures != null and not (p["structure"] as Dictionary).is_empty():
		s.structures.commit_place(p["structure"])   # Phase 205: the road is the builder's, dismantled under the same rules
	s._mark_dirty(tile)
	e._push_inventory(player_id)
	var row := RoadRules.row_for_material(material)
	if s.is_authoritative:
		WorkSkills.grant(s.player_registry, player_id, WorkSkills.row("pave"), maxi(int(row.get("xp", 1)), 1))   # the work row x the surface's xp
	var xz: Vector2 = span["xz"]
	var top := float(span["top"])
	GameBus.block_placed.emit(material, Vector3(xz.x, top, xz.y))
	GameBus.block_edit_resolved.emit(tile, top)
	GameBus.block_span_edited.emit(tile, float(span["bottom"]), top)   # #913 review
	GameBus.block_edit_span.emit(tile, float(span["bottom"]), top)
	GameBus.block_changed.emit(RoadRules.OP, Vector3(xz.x, top, xz.y), Vector3.UP, material)
	_notice(player_id, RoadRules.key("laid"), [I18n.ref("item", material)])
	return true

## The edit itself, shared by the host and every client: the top layer becomes `material`.
func _write(tile: Vector2i, bottom: float, top: float, material: String, level: int) -> void:
	e._append_edit(tile, { "op": "remove", "bottom": bottom, "top": top }, false)
	e._append_edit(tile, { "op": "add", "bottom": bottom, "top": top, "material": material })
	s._rebuild_chunk_at_tile(tile, level)

## Client: the host's `block_changed` ("pave", the tile's point, up, material) applied to this slice's own runs.
## `{ applied, tile, new_h, pos, material }` as `_apply_edit` answers.
func apply_wire(position: Vector3, _normal: Vector3, material: String, level: int = EditRemesh.NEIGHBOUR) -> Dictionary:
	if not RoadRules.is_road_material(material) or not GameData.MATERIALS.has(material):
		return { "applied": false }
	# The host validated the tile against its own runs; the client writes the span the host names (its top layer at
	# `position.y`), never re-judging it on its own copy, so the two logs stay the same even where they had drifted.
	var probe: Dictionary = s._resolve_edit_tile("place", position, Vector3.UP, {})
	var tile: Vector2i = probe["tile"]
	var top := position.y
	if not VoxelConsts.edit_height_ok(top) or s.get_runs_at_tile(tile).is_empty() or top - s.STEP_HEIGHT < s.BEDROCK_DEPTH:   # Phase 398
		return { "applied": false }
	_write(tile, top - s.STEP_HEIGHT, top, material, level)
	var xz: Vector2 = probe["xz"]
	return { "applied": true, "tile": tile, "new_h": top, "pos": Vector3(xz.x, top, xz.y), "material": material }
