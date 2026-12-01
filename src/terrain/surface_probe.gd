extends RefCounted
## Phase 305 — the height and normal of a drawn ground mesh under a point (x, z): the triangle of the built mesh
## that covers it. Shared by trees, loose items, boulders and ground cover so their drawn base sits on the surface
## the player sees, not on the analytic height the mesh only approximates.

## Highest surface under (x, z) in the triangles of `vertices` (indexed by `indices`, or three per triangle when
## `indices` is empty), as `{ "y": float, "normal": Vector3 }`; `{}` when no triangle covers the point.
## Vertices are in the same space as `xz` (the caller adds the chunk's offset).
static func sample(vertices: PackedVector3Array, indices: PackedInt32Array, xz: Vector2) -> Dictionary:
	var tri_count := (indices.size() if not indices.is_empty() else vertices.size()) / 3
	var best: Dictionary = {}
	for t in tri_count:
		var ia := indices[t * 3] if not indices.is_empty() else t * 3
		var ib := indices[t * 3 + 1] if not indices.is_empty() else t * 3 + 1
		var ic := indices[t * 3 + 2] if not indices.is_empty() else t * 3 + 2
		var a := vertices[ia]
		var b := vertices[ib]
		var c := vertices[ic]
		var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(det) < 1.0e-9:
			continue   # a vertical or degenerate triangle covers no area from above
		var l1 := ((b.z - c.z) * (xz.x - c.x) + (c.x - b.x) * (xz.y - c.z)) / det
		var l2 := ((c.z - a.z) * (xz.x - c.x) + (a.x - c.x) * (xz.y - c.z)) / det
		var l3 := 1.0 - l1 - l2
		const EPS := -1.0e-6
		if l1 < EPS or l2 < EPS or l3 < EPS:
			continue
		var y := l1 * a.y + l2 * b.y + l3 * c.y
		if best.is_empty() or y > float(best["y"]):
			var n := (b - a).cross(c - a).normalized()
			best = { "y": y, "normal": n if n.y >= 0.0 else -n }
	return best
