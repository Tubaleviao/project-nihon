extends RefCounted
## Phase 305 — the ground as it is drawn: the height of the built mesh under a point, so a tree, a loose item or a
## tuft of cover sits on the surface the player sees instead of the analytic height the mesh only approximates.
## Reads the `ChunkSurface` nodes in the `drawn_ground` group (full-detail chunks and LOD chunks alike). Where two
## cover the point (a level change cross-fading), the newest one is used: the level being faded in.

## Extent (m) a rect cache is trusted at; the rect of each surface is cached in its meta.
const RECT_META := "ground_rect"

## The surface a surface's local rect and position cover `scene_xz` with, newest first. `null` when none does.
static func surface_at(tree: SceneTree, scene_xz: Vector2) -> Node:
	var best: Node = null
	for n in tree.get_nodes_in_group("drawn_ground"):
		var s := n as Node3D
		if s == null or not s.is_inside_tree():
			continue
		var rect := surface_rect(s)
		if rect.has_point(scene_xz) and (best == null or int(s.get("serial")) > int(best.get("serial"))):
			if not (s.call("ground_at", scene_xz - Vector2(s.global_position.x, s.global_position.z)) as Dictionary).is_empty():
				best = s
	return best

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
	var r: Dictionary = s.call("ground_at", scene_xz - Vector2((s as Node3D).global_position.x, (s as Node3D).global_position.z))
	return float(r["y"]) + (s as Node3D).global_position.y - origin.y

## The logical xz extent of a surface (what a `ground_drawn` handler compares positions with).
static func logical_rect(s: Node3D, origin: Vector3) -> Rect2:
	if not s.is_inside_tree():
		return Rect2()
	var r := surface_rect(s)
	return Rect2(r.position - Vector2(origin.x, origin.z), r.size)
