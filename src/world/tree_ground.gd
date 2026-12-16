extends RefCounted
## Phase 305 — a tree's drawn base sits on the ground as drawn. The logical position (the host's records, the chop
## ray, felling) never changes; only the drawn transform moves, by the gap between the analytic height the tree was
## placed at and the height of the built mesh under it (`DrawnGround`), less a small sink so a slope shows no gap
## under the uphill side of a trunk.

const DrawnGround := preload("res://src/terrain/drawn_ground.gd")

## How far (m) a trunk base sits below the drawn surface.
const SINK := 0.03
## A drawn offset beyond this is a mesh that is not the ground under the tree (a roof, an overhang): ignored.
const MAX_SHIFT := 16.0

## `pos` (logical) moved to stand on the drawn ground; `pos` itself when no mesh is drawn under it.
static func drawn_pos(slice: Node, pos: Vector3) -> Vector3:
	if not slice.is_inside_tree():
		return pos
	var h := DrawnGround.height_at(slice.get_tree(), slice._origin.value, Vector2(pos.x, pos.z))
	if is_nan(h):
		return pos
	var dy := h - SINK - pos.y
	if absf(dy) > MAX_SHIFT:
		return pos
	return Vector3(pos.x, pos.y + dy, pos.z)

## Re-place the standing trees of `slice` whenever a ground surface is drawn; `unwire` drops it (the bound callable is equal).
static func wire(slice: Node) -> void:
	if not GameBus.ground_drawn.is_connected(replace_under.bind(slice)):
		GameBus.ground_drawn.connect(replace_under.bind(slice))

static func unwire(slice: Node) -> void:
	if GameBus.ground_drawn.is_connected(replace_under.bind(slice)):
		GameBus.ground_drawn.disconnect(replace_under.bind(slice))

## Re-place the standing trees under a freshly drawn `surface`.
static func replace_under(surface: Node, slice: Node) -> void:
	if not slice.is_inside_tree() or not (surface is Node3D) or not (surface as Node3D).is_inside_tree():
		return
	var rect := DrawnGround.logical_rect(surface as Node3D, slice._origin.value)
	if not rect.has_area():
		return   # still indexing (or no triangles): it is signalled again once indexed
	for tid in slice._trees:
		var tree: Dictionary = slice._trees[tid]
		var pos: Vector3 = tree["position"]
		if tree["state"] != "standing" or not rect.has_point(Vector2(pos.x, pos.z)):
			continue
		var pool: Node = slice._tree_pool(tree)
		if pool != null and int(tree["mi"]) >= 0:
			pool.set_transform(int(tree["mi"]), slice._fall.growth_transform(tid, pos))
