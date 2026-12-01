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
		var r := sample_triangle(vertices, indices, t, xz)
		if not r.is_empty() and (best.is_empty() or float(r["y"]) > float(best["y"])):
			best = r
	return best

## The surface of triangle number `t` under `xz` as `{ y, normal }`, `{}` when it does not cover the point.
static func sample_triangle(vertices: PackedVector3Array, indices: PackedInt32Array, t: int, xz: Vector2) -> Dictionary:
	var ia := indices[t * 3] if not indices.is_empty() else t * 3
	var ib := indices[t * 3 + 1] if not indices.is_empty() else t * 3 + 1
	var ic := indices[t * 3 + 2] if not indices.is_empty() else t * 3 + 2
	var a := vertices[ia]
	var b := vertices[ib]
	var c := vertices[ic]
	var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
	if absf(det) < 1.0e-9:
		return {}   # a vertical or degenerate triangle covers no area from above
	var l1 := ((b.z - c.z) * (xz.x - c.x) + (c.x - b.x) * (xz.y - c.z)) / det
	var l2 := ((c.z - a.z) * (xz.x - c.x) + (a.x - c.x) * (xz.y - c.z)) / det
	var l3 := 1.0 - l1 - l2
	const EPS := -1.0e-6
	if l1 < EPS or l2 < EPS or l3 < EPS:
		return {}
	var n := (b - a).cross(c - a).normalized()
	return { "y": l1 * a.y + l2 * b.y + l3 * c.y, "normal": n if n.y >= 0.0 else -n }

## Cell size (m) of the triangle grid `build_grid` makes.
const GRID_CELL := 4.0

## Index the triangles of a mesh by the grid cells their xz bounds touch: `{ Vector2i cell: PackedInt32Array of
## triangle numbers }`, so `sample_grid` tests a few triangles instead of the whole chunk.
static func build_grid(vertices: PackedVector3Array, indices: PackedInt32Array) -> Dictionary:
	var grid: Dictionary = {}
	var tri_count := (indices.size() if not indices.is_empty() else vertices.size()) / 3
	for t in tri_count:
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for k in 3:
			var v := vertices[indices[t * 3 + k] if not indices.is_empty() else t * 3 + k]
			lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.z))
			hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.z))
		for cx in range(floori(lo.x / GRID_CELL), floori(hi.x / GRID_CELL) + 1):
			for cz in range(floori(lo.y / GRID_CELL), floori(hi.y / GRID_CELL) + 1):
				var key := Vector2i(cx, cz)
				var list: PackedInt32Array = grid.get(key, PackedInt32Array())
				list.append(t)
				grid[key] = list
	return grid

## `sample` through a grid from `build_grid`: only the triangles of the point's cell are tested.
static func sample_grid(vertices: PackedVector3Array, indices: PackedInt32Array, grid: Dictionary, xz: Vector2) -> Dictionary:
	var key := Vector2i(floori(xz.x / GRID_CELL), floori(xz.y / GRID_CELL))
	if not grid.has(key):
		return {}
	var tris: PackedInt32Array = grid[key]
	var best: Dictionary = {}
	for t in tris:
		var r := sample_triangle(vertices, indices, t, xz)
		if not r.is_empty() and (best.is_empty() or float(r["y"]) > float(best["y"])):
			best = r
	return best
