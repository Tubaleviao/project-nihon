class_name MeshSurface
extends RefCounted
## Phase 247 / 305 — the height and normal of a chunk's DRAWN surface under (x, z): the triangle of its built mesh that
## covers the point, so a tuft, a tree or a boulder sits on the smooth surface instead of the run top. Pure: takes the
## build's `vertices`, `normals` and `indices` arrays (chunk-local metres).

## `{ y, normal, tri }` of the highest triangle covering `xz`, `{}` when none does. `tri` is the first index of the
## triangle in `indices`. The highest one wins, so a ledge's top is found rather than the floor under it.
static func sample(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, xz: Vector2) -> Dictionary:
	var best := {}
	var i := 0
	while i + 2 < indices.size():
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var w := _barycentric(xz, Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z))
		if not w.is_empty():
			var y: float = w[0] * a.y + w[1] * b.y + w[2] * c.y
			if best.is_empty() or y > float(best["y"]):
				var n: Vector3 = (normals[indices[i]] * w[0] + normals[indices[i + 1]] * w[1] + normals[indices[i + 2]] * w[2]).normalized()
				best = { "y": y, "normal": n, "tri": i }
		i += 3
	return best

static func _barycentric(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> Array:
	var d := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
	if absf(d) < 1e-9:
		return []
	var u := ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / d
	var v := ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / d
	var t := 1.0 - u - v
	var e := -1e-6
	if u < e or v < e or t < e:
		return []
	return [u, v, t]

## The slope in degrees of a surface normal (0 flat, 90 vertical).
static func slope_degrees(normal: Vector3) -> float:
	return rad_to_deg(acos(clampf(normal.normalized().y, -1.0, 1.0)))
