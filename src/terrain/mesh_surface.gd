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

## A triangle grid over a built mesh, so a point query reads the few triangles of its own cell instead of the whole
## index buffer (a full-detail chunk has about 8,000 triangles and a ground-cover pass asks about 12,000 points).
## `cell` metres a side, `cells` per side, starting at `origin` (the chunk's corner in the mesh's own space). A
## triangle is in every cell its bounding box touches; a vertical one (no area seen from above) in none. Built once
## per mesh, on the worker that needs it; pure.
static func build_index(vertices: PackedVector3Array, indices: PackedInt32Array, origin: Vector2, cell: float, cells: int) -> Dictionary:
	var buckets: Array = []
	buckets.resize(cells * cells)
	var inv := 1.0 / cell
	var i := 0
	while i + 2 < indices.size():
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var area := (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
		if absf(area) > 1e-9:
			var x0 := clampi(floori((minf(a.x, minf(b.x, c.x)) - origin.x) * inv), 0, cells - 1)
			var x1 := clampi(floori((maxf(a.x, maxf(b.x, c.x)) - origin.x) * inv), 0, cells - 1)
			var z0 := clampi(floori((minf(a.z, minf(b.z, c.z)) - origin.y) * inv), 0, cells - 1)
			var z1 := clampi(floori((maxf(a.z, maxf(b.z, c.z)) - origin.y) * inv), 0, cells - 1)
			for cz in range(z0, z1 + 1):
				for cx in range(x0, x1 + 1):
					var at := cz * cells + cx
					var bucket: Variant = buckets[at]
					buckets[at] = null   # taken out so the append edits it in place instead of copying it
					if bucket == null:
						bucket = PackedInt32Array()
					bucket.append(i)
					buckets[at] = bucket
		i += 3
	return { "origin": origin, "inv": inv, "cells": cells, "buckets": buckets }

## `sample` through an index from `build_index`: the same answer (`{ y, normal, tri }`, `{}` when no triangle covers
## `xz`), reading only the cell's triangles.
static func sample_indexed(index: Dictionary, vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, xz: Vector2) -> Dictionary:
	var cells: int = index["cells"]
	var inv: float = index["inv"]
	var o: Vector2 = index["origin"]
	var cx := floori((xz.x - o.x) * inv)
	var cz := floori((xz.y - o.y) * inv)
	if cx < 0 or cz < 0 or cx >= cells or cz >= cells:
		return {}
	var tris: Variant = (index["buckets"] as Array)[cz * cells + cx]
	if tris == null:
		return {}
	var best := {}
	for i: int in (tris as PackedInt32Array):
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var w := _barycentric(xz, Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z))
		if w.is_empty():
			continue
		var y: float = w[0] * a.y + w[1] * b.y + w[2] * c.y
		if best.is_empty() or y > float(best["y"]):
			best = { "y": y, "tri": i, "w": w }
	if not best.is_empty():
		var t: int = best["tri"]
		var w: Array = best["w"]
		best["normal"] = (normals[indices[t]] * w[0] + normals[indices[t + 1]] * w[1] + normals[indices[t + 2]] * w[2]).normalized()
	return best
