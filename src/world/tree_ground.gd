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

## Re-place the standing trees under a freshly drawn `surface`.
static func replace_under(slice: Node, surface: Node) -> void:
	if not slice.is_inside_tree() or not (surface is Node3D):
		return
	var rect := DrawnGround.logical_rect(surface as Node3D, slice._origin.value)
	for tid in slice._trees:
		var tree: Dictionary = slice._trees[tid]
		var pos: Vector3 = tree["position"]
		if tree["state"] != "standing" or not rect.has_point(Vector2(pos.x, pos.z)):
			continue
		var pool: Node = slice._tree_pool(tree)
		if pool != null and int(tree["mi"]) >= 0:
			pool.set_transform(int(tree["mi"]), slice._fall.growth_transform(tid, pos))

## Connect the slice to the bus: a drawn surface re-places the trees on it.
static func wire(slice: Node) -> void:
	GameBus.ground_drawn.connect(func(surface: Node) -> void:
		if is_instance_valid(slice):
			replace_under(slice, surface))
