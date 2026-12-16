extends RefCounted
## Phase 305 — the ground as it is drawn: the height of the built mesh under a point, so a tree, a loose item or a
## tuft of cover sits on the surface the player sees instead of the analytic height the mesh only approximates.
## Reads the `ChunkSurface` nodes in the `drawn_ground` group (full-detail chunks and LOD chunks alike). Where two
## cover the point (a level change cross-fading), the newest one is used: the level being faded in.

## Meta key under which each surface caches its local xz extent (`local_rect`), read once by `surface_rect`.
const RECT_META := "ground_rect"

const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")

## Phase 319 (#787): the indexed surfaces by the 128 m cell their extent covers (scene space), rebuilt when a surface
## appears, is indexed, moves or leaves (`ChunkSurface.generation`), so a query reads the few surfaces over its cell
## instead of walking the whole group.
const CELL_M := 128.0
static var _cells: Dictionary = {}
static var _cells_generation := -1
## Rebuilds of the cell index so far (the suite reads it).
static var index_rebuilds := 0

static func _cell_of(xz: Vector2) -> Vector2i:
	return Vector2i(floori(xz.x / CELL_M), floori(xz.y / CELL_M))

static var _pending: Array = []

## True while a group node's worker index runs; a node without `index_pending` counts as pending (never read).
static func _pending_of(s: Node) -> bool:
	return not s.has_method("index_pending") or bool(s.call("index_pending"))

static func _ensure_cells(tree: SceneTree) -> void:
	# A surface skipped for its worker index still running: asking adopts a finished one, which bumps the generation.
	for s in _pending:
		if is_instance_valid(s):
			_pending_of(s)
	if _cells_generation == ChunkSurface.generation:
		return
	_cells = {}
	_pending = []
	_cells_generation = ChunkSurface.generation
	index_rebuilds += 1
	for n in tree.get_nodes_in_group("drawn_ground"):
		var s := n as Node3D
		if s == null or not s.is_inside_tree():
			continue
		if _pending_of(s):
			_pending.append(s)
			continue
		var r := surface_rect(s)
		var lo := _cell_of(r.position)
		var hi := _cell_of(r.end)
		for cx in range(lo.x, hi.x + 1):
			for cz in range(lo.y, hi.y + 1):
				var k := Vector2i(cx, cz)
				if not _cells.has(k):
					_cells[k] = []
				(_cells[k] as Array).append(s)

## The surface a surface's local rect and position cover `scene_xz` with, newest first. `null` when none does.
static func surface_at(tree: SceneTree, scene_xz: Vector2) -> Node:
	_ensure_cells(tree)
	return surface_in(_cells.get(_cell_of(scene_xz), []), scene_xz)

## The same walk over the whole group (what `surface_at` answered before the cell index; the suite compares them).
static func surface_at_walk(tree: SceneTree, scene_xz: Vector2) -> Node:
	return surface_in(tree.get_nodes_in_group("drawn_ground"), scene_xz)

## `surface_at` over a list of surfaces (a snapshot from `surfaces_near`, or the whole group).
static func surface_in(surfaces: Array, scene_xz: Vector2) -> Node:
	var best: Node = null
	for n in surfaces:
		var s := n as Node3D
		if s == null or not s.is_inside_tree() or _pending_of(s):
			continue
		var rect := surface_rect(s)
		if rect.has_point(scene_xz) and (best == null or int(s.get("serial")) > int(best.get("serial"))):
			if not (s.call("ground_at", scene_xz - Vector2(s.global_position.x, s.global_position.z)) as Dictionary).is_empty():
				best = s
	return best

## A snapshot of the indexed surfaces whose extent meets the circle of `radius` round logical `xz`, newest first, for
## many lookups in one frame (each `height_at` alone walks the whole group and reads every surface's node state).
## Entries are `{ node, rect (scene space), pos (xz of the node) , y }`; pass the array to `height_in`.
static func surfaces_near(tree: SceneTree, origin: Vector3, xz: Vector2, radius: float) -> Array:
	var out: Array = []
	if tree == null:
		return out
	var c := xz + Vector2(origin.x, origin.z)
	var box := Rect2(c - Vector2(radius, radius), Vector2(radius, radius) * 2.0)
	for n in tree.get_nodes_in_group("drawn_ground"):
		var s := n as Node3D
		if s != null and s.is_inside_tree() and not _pending_of(s):
			var r := surface_rect(s)
			if r.intersects(box):
				var gp := s.global_position
				out.append({ "node": s, "rect": r, "pos": Vector2(gp.x, gp.z), "y": gp.y, "serial": int(s.get("serial")) })
	out.sort_custom(func(a, b): return a["serial"] > b["serial"])
	return out

## `height_at` through a snapshot from `surfaces_near`: the newest surface that covers the point and has ground there.
static func height_in(surfaces: Array, origin: Vector3, xz: Vector2) -> float:
	var scene_xz := xz + Vector2(origin.x, origin.z)
	for e in surfaces:
		if is_instance_valid(e["node"]) and (e["rect"] as Rect2).has_point(scene_xz):   # a snapshot can outlive a surface
			var r: Dictionary = (e["node"] as Node).call("ground_at", scene_xz - (e["pos"] as Vector2))
			if not r.is_empty():
				return float(r["y"]) + float(e["y"]) - origin.y
	return NAN

## A surface's xz extent in scene space.
static func surface_rect(s: Node3D) -> Rect2:
	if not s.has_meta(RECT_META):
		s.set_meta(RECT_META, s.call("local_rect"))
	var r: Rect2 = s.get_meta(RECT_META)
	return Rect2(r.position + Vector2(s.global_position.x, s.global_position.z), r.size)

## The drawn height at logical `xz` (the scene origin offset is `origin`), in logical y; NAN when no mesh is drawn there.
static func height_at(tree: SceneTree, origin: Vector3, xz: Vector2) -> float:
	if tree == null:
		return NAN
	var scene_xz := xz + Vector2(origin.x, origin.z)
	var s := surface_at(tree, scene_xz)
	if s == null:
		return NAN
	var gp := (s as Node3D).global_position
	var r: Dictionary = s.call("ground_at", scene_xz - Vector2(gp.x, gp.z))   # surface_at already proved it non-empty
	return float(r["y"]) + gp.y - origin.y if not r.is_empty() else NAN

## The logical xz extent of a surface (what a `ground_drawn` handler compares positions with).
static func logical_rect(s: Node3D, origin: Vector3) -> Rect2:
	if not s.is_inside_tree() or _pending_of(s):
		return Rect2()
	var r := surface_rect(s)
	return Rect2(r.position - Vector2(origin.x, origin.z), r.size)
