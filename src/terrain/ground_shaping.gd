extends RefCounted
## Phase 301 — the geometry of the three ground-shaping ops (fill, flatten, smooth), pure and static like
## `DigBrush`: integer millimetres, tiles walked `tx` ascending then `tz` ascending, so the host and every client
## turn one op into the same spans. The op is `DigBrush`'s `{ shape, centre, radius, k }`; flatten's plane is its
## centre's `y`.
##
## Columns (plain input): `{ Vector2i(tx, tz): [[bottom, top, natural], ...] }` in mm, every run of the tile (placed
## ones too, `natural` false) ascending. A placed run is never cut, never moved and never filled into.
##
## * `fill`: per tile, the natural ground top `g` under the brush's top, and the cells from `g` up while the cell's
##   sample point is inside `smooth_union(brush, ground)` (the ground being the half-space under `g`), stopping
##   under any run above: a smooth union with the ground that never floats and never overhangs.
## * `flatten`: per tile of the footprint (tile middles within `radius` of the centre, horizontally), the natural
##   top `g` of the run standing at the plane: cells above the plane removed top down (only what the tool cuts, at
##   most `max_mm` per hold), and below it filled up to the plane (at most `max_mm`, never into a run above).
## * `smooth`: column tops of the footprint relax toward their neighbours by whole steps moved from a higher
##   column to a lower neighbour, so the sum of the heights never changes (see `smooth`).

const DigBrush := preload("res://src/terrain/dig_brush.gd")
const TerrainCsg := preload("res://src/terrain/terrain_csg.gd")

const OPS := ["fill", "flatten", "smooth"]
const TILE_MM := DigBrush.TILE_MM
const STEP_MM := DigBrush.STEP_MM
const NEIGHBOURS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

## The op of a `kind` hold that hit the ground at `hit` (metres) with `normal`. A fill's brush is pushed half a radius
## OUT of the ground (it adds what the brush holds above the surface); flatten and smooth sit on the hit, `x`/`z` a
## quarter tile into the face it hit and `y` on the nearest step (the plane a flatten's first hit sets).
static func aim_op(kind: String, shape: String, hit: Vector3, normal: Vector3, radius_mm: int, k_mm: int) -> Dictionary:
	var n := normal.normalized() if normal.length() > 0.0001 else Vector3.UP
	if kind == "fill":
		return DigBrush.make_op(shape, hit, -n, radius_mm, k_mm)
	var x := roundi(hit.x * 1000.0 - n.x * TILE_MM * 0.25)
	var y := roundi(hit.y * 1000.0)
	var z := roundi(hit.z * 1000.0 - n.z * TILE_MM * 0.25)
	return {
		"shape": shape,
		"centre": [floori(float(x) / TILE_MM) * TILE_MM + TILE_MM / 2, roundi(float(y) / STEP_MM) * STEP_MM,
			floori(float(z) / TILE_MM) * TILE_MM + TILE_MM / 2],
		"radius": radius_mm,
		"k": k_mm,
	}

## The tiles whose middle lies within `radius` of the centre horizontally, in walk order.
static func footprint(op: Dictionary) -> Array:
	var out: Array = []
	var b := DigBrush.bounds(op)
	var c: Array = op["centre"]
	var r: int = op["radius"]
	for tx in range(b[0], b[1] + 1):
		var dx: int = tx * TILE_MM + TILE_MM / 2 - int(c[0])
		for tz in range(b[2], b[3] + 1):
			var dz: int = tz * TILE_MM + TILE_MM / 2 - int(c[2])
			if dx * dx + dz * dz <= r * r:
				out.append(Vector2i(tx, tz))
	return out

## Index of the highest run whose `field` (0 bottom, 1 top) is at most `limit` (strictly below with `strict`), -1 for none.
static func _run_under(runs: Array, field: int, limit: int, strict: bool = false) -> int:
	var best := -1
	for i in runs.size():
		var v: int = runs[i][field]
		if v < limit or (not strict and v == limit):
			best = i
	return best

## Fill: `[[tx, tz, bottom, top], ...]`, one added span per tile (see the header). `ceiling_mm` is the build ceiling.
static func fill(op: Dictionary, columns: Dictionary, ceiling_mm: int) -> Array:
	var out: Array = []
	var b := DigBrush.bounds(op)
	var top_lim: int = int(op["centre"][1]) + int(op["radius"])
	var k: int = op["k"]
	for tx in range(b[0], b[1] + 1):
		var px := tx * TILE_MM + TILE_MM / 2
		for tz in range(b[2], b[3] + 1):
			var runs: Array = columns.get(Vector2i(tx, tz), [])
			var i := _run_under(runs, 1, top_lim)
			if i < 0 or not bool(runs[i][2]):
				continue
			var g: int = runs[i][1]
			var cap := ceiling_mm
			if i + 1 < runs.size():
				cap = mini(cap, int(runs[i + 1][0]))
			var pz := tz * TILE_MM + TILE_MM / 2
			var top := g
			var cb := g
			while cb + STEP_MM <= cap and cb < top_lim:
				var py := cb + DigBrush.SAMPLE_Y
				if TerrainCsg.smooth_union(DigBrush.shape_sd(op, px, py, pz), py - g, k) >= 0:
					break
				top = cb + STEP_MM
				cb += STEP_MM
			if top > g:
				out.append([tx, tz, g, top])
	return out

## Flatten to the plane `op.centre.y`: `{ removes: [[tx, tz, PackedInt32Array spans]], volume: { material: cells },
## veins: { id: { vein, cells } }, adds: [[tx, tz, bottom, top]] }`. `classify(tx, tz, cell_bottom)` and `cuts` as in
## `DigBrush.rasterise`: a cell of a material the tool does not cut stops the cut in that column.
static func flatten(op: Dictionary, columns: Dictionary, classify: Callable, cuts: Dictionary, max_mm: int) -> Dictionary:
	var plane: int = op["centre"][1]
	var removes: Array = []
	var adds: Array = []
	var volume: Dictionary = {}
	var veins: Dictionary = {}
	for tile in footprint(op):
		var runs: Array = columns.get(tile, [])
		var i := _run_under(runs, 0, plane)
		if i < 0 or not bool(runs[i][2]):
			continue
		var rb: int = runs[i][0]
		var g: int = runs[i][1]
		var above: Array = runs[i + 1] if i + 1 < runs.size() else []
		if g > plane:
			if not above.is_empty() and not bool(above[2]) and int(above[0]) <= g:
				continue   # a placed block stands on this ground: it keeps its footing
			var cells := PackedInt32Array()
			var lo := maxi(maxi(plane, g - max_mm), maxi(rb, DigBrush.BEDROCK_MM))
			var cb := g - STEP_MM
			while cb >= lo:
				var c: Dictionary = classify.call(tile.x, tile.y, cb)
				var material := str(c.get("material", ""))
				if not cuts.has(material):
					break
				cells.insert(0, cb)
				var vein: Dictionary = c.get("vein", {})
				if vein.is_empty():
					volume[material] = int(volume.get(material, 0)) + 1
				else:
					var id := str(vein["id"])
					if not veins.has(id):
						veins[id] = { "vein": vein, "cells": 0 }
					veins[id]["cells"] = int(veins[id]["cells"]) + 1
				cb -= STEP_MM
			if not cells.is_empty():
				removes.append([tile.x, tile.y, DigBrush.spans_of(cells)])
		elif g < plane:
			var cap := mini(plane, g + max_mm)
			if not above.is_empty():
				cap = mini(cap, int(above[0]))
			var top := g + ((cap - g) / STEP_MM) * STEP_MM
			if top > g:
				adds.append([tile.x, tile.y, g, top])
	return { "removes": removes, "volume": volume, "veins": veins, "adds": adds }

## Smooth: `{ removes: [[tx, tz, PackedInt32Array spans]], adds: [[tx, tz, bottom, top, fill]] }`.
##
## A column takes part when its top run (the highest one starting under the brush's top) is natural, its top lies
## within two radii of the centre and nothing sits on it. Then, repeatedly, the adjacent pair (4-neighbours, both
## taking part) with the largest height difference of at least two steps moves one step from the higher column to
## the lower one, while: the giver's top cell is cut by the tool and is no vein's; a column only gives or only
## receives in a hold, at most `max_steps` steps; and no difference touching either column grows to the pair's own
## (so the largest step never grows, and the pair's falls by two steps). Ties go to the first pair in walk order.
## Heights only move between columns, so their sum is unchanged; every moved cell is tagged with the giver's
## classified material (`classify(...).material`: its fill, else the soil or rock its depth gives), so on the
## receiver it yields and shows what was moved, never what the receiver's depth would make of it.
static func smooth(op: Dictionary, columns: Dictionary, classify: Callable, cuts: Dictionary, max_steps: int, ceiling_mm: int) -> Dictionary:
	var cy: int = op["centre"][1]
	var r: int = op["radius"]
	var order: Array = []
	var h0: Dictionary = {}
	var h: Dictionary = {}
	var lo: Dictionary = {}
	var cap: Dictionary = {}
	for tile in footprint(op):
		var runs: Array = columns.get(tile, [])
		var i := _run_under(runs, 0, cy + r, true)
		if i < 0 or not bool(runs[i][2]):
			continue
		var top: int = runs[i][1]
		var c := ceiling_mm if i + 1 >= runs.size() else mini(ceiling_mm, int(runs[i + 1][0]))
		if absi(top - cy) > 2 * r or c < top + STEP_MM:
			continue
		order.append(tile)
		h0[tile] = top
		h[tile] = top
		lo[tile] = maxi(int(runs[i][0]), DigBrush.BEDROCK_MM)
		cap[tile] = c
	var role: Dictionary = {}   # tile -> -1 gives, +1 receives
	var tags: Dictionary = {}   # receiver tile -> [material of each added cell, bottom up]
	var budget := max_steps * STEP_MM
	while true:
		var best_a := Vector2i.ZERO
		var best_b := Vector2i.ZERO
		var best_d := 2 * STEP_MM - 1
		var best_fill := ""
		for a in order:
			if int(role.get(a, -1)) > 0 or int(h0[a]) - int(h[a]) >= budget or int(h[a]) - STEP_MM < int(lo[a]):
				continue
			var giver_ok := -1   # unknown until a pair needs it
			var fill := ""
			for off in NEIGHBOURS:
				var nb: Vector2i = a + off
				if not h.has(nb) or int(role.get(nb, 1)) < 0:
					continue
				var d: int = int(h[a]) - int(h[nb])
				if d <= best_d or int(h[nb]) - int(h0[nb]) >= budget or int(h[nb]) + STEP_MM > int(cap[nb]):
					continue
				if not _keeps_max(h, a, nb, d):
					continue
				if giver_ok < 0:
					var cl: Dictionary = classify.call(a.x, a.y, int(h[a]) - STEP_MM)
					giver_ok = 1 if cuts.has(str(cl.get("material", ""))) and (cl.get("vein", {}) as Dictionary).is_empty() else 0
					fill = str(cl.get("material", ""))
				if giver_ok == 0:
					break
				best_a = a
				best_b = nb
				best_d = d
				best_fill = fill
		if best_d < 2 * STEP_MM:
			break
		h[best_a] = int(h[best_a]) - STEP_MM
		h[best_b] = int(h[best_b]) + STEP_MM
		role[best_a] = -1
		role[best_b] = 1
		var list: Array = tags.get(best_b, [])
		list.append(best_fill)
		tags[best_b] = list
	var removes: Array = []
	var adds: Array = []
	for tile in order:
		var now: int = h[tile]
		var was: int = h0[tile]
		if now < was:
			removes.append([tile.x, tile.y, PackedInt32Array([now, was])])
		elif now > was:
			var list: Array = tags[tile]
			var start := was
			for j in list.size():
				var cb := was + j * STEP_MM
				if j + 1 == list.size() or str(list[j + 1]) != str(list[j]):
					adds.append([tile.x, tile.y, start, cb + STEP_MM, str(list[j])])
					start = cb + STEP_MM
	return { "removes": removes, "adds": adds, "volume": {}, "veins": {} }

## A step moved from `a` to `b` (difference `d`) leaves every other difference touching either below `d`.
static func _keeps_max(h: Dictionary, a: Vector2i, b: Vector2i, d: int) -> bool:
	var ha: int = int(h[a]) - STEP_MM
	var hb: int = int(h[b]) + STEP_MM
	for off in NEIGHBOURS:
		var n: Vector2i = a + off
		if n != b and h.has(n) and absi(ha - int(h[n])) >= d:
			return false
		var m: Vector2i = b + off
		if m != a and h.has(m) and absi(hb - int(h[m])) >= d:
			return false
	return true

## Phase 301 review — the first `cells` cells of `adds` (`[[tx, tz, bottom, top, ...rest]]`), lowest first (ties in
## walk order), as adds of the same shape: a fill the pack pays only in part fills the deepest ground first, and
## every column's kept part still starts at its own bottom. Pure, so every peer keeps the same cells.
static func lowest_cells(adds: Array, cells: int) -> Array:
	var cand: Array = []   # [cell bottom, add index]
	for i in adds.size():
		var cb: int = adds[i][2]
		while cb < int(adds[i][3]):
			cand.append([cb, i])
			cb += STEP_MM
	cand.sort_custom(func(x, y): return int(x[0]) < int(y[0]) if int(x[0]) != int(y[0]) else int(x[1]) < int(y[1]))
	var take: Dictionary = {}
	for j in mini(maxi(cells, 0), cand.size()):
		take[cand[j][1]] = int(take.get(cand[j][1], 0)) + 1
	var out: Array = []
	for i in adds.size():
		var n: int = take.get(i, 0)
		if n > 0:
			var a: Array = (adds[i] as Array).duplicate()
			a[3] = int(a[2]) + n * STEP_MM
			out.append(a)
	return out
