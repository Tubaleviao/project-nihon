class_name RoadMap
extends RefCounted
## Phase 235 — roads on the minimap and the map: a pure client-side projection of the voxel edits the slice already
## holds (never a wire message). A tile is a road when the last op that touched its top layer was an `add` of a road
## material (`RoadRules.is_road_material`); adjacent road tiles are joined by line segments, so a laid strip draws as
## a line, not as a field of dots.

const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")

## True when the op log `ops` of a tile leaves a road material on its top layer: replayed in order, a road `add`
## sets the span, a `remove` touching the span or an add of another material overlapping it clears it for good, and
## an add of another material above the span only covers it: the road shows again once a later `remove` takes that
## cover away (a block placed on a road, then mined).
static func ops_leave_road(ops: Array) -> bool:
	var eps := 0.000001
	var road := false
	var bottom := 0.0
	var top := 0.0
	var covers: Array = []   # [bottom, top] of the blocks laid above the road's span and not yet removed
	for op in ops:
		if not (op is Dictionary):
			continue
		var o: Dictionary = op
		var b := float(o.get("bottom", 0.0))
		var t := float(o.get("top", 0.0))
		if t <= b:
			continue
		var kind := str(o.get("op", ""))
		if kind == "add":
			if RoadRules.is_road_material(str(o.get("material", ""))):
				road = true
				bottom = b
				top = t
				covers = []
			elif road and t > bottom + eps:
				if b < top - eps:
					road = false   # laid into the road's span: replaced
				else:
					covers.append([b, t])
		elif kind == "remove" and road:
			if t > bottom + eps and b < top - eps:
				road = false
			else:
				var kept: Array = []
				for c: Array in covers:
					var cb := float(c[0])
					var ct := float(c[1])
					if not (b < ct - eps and t > cb + eps):
						kept.append(c)
						continue
					if cb < b - eps:
						kept.append([cb, b])   # the part under the mined span stays
					if ct > t + eps:
						kept.append([t, ct])   # and the part above it
				covers = kept
	return road and covers.is_empty()

## Every road tile among `edits` (`{ "x,z": [ops] }`, the slice's `get_edits` shape), as `Vector2i` tiles.
static func road_tiles(edits: Dictionary) -> Array:
	var out: Array = []
	for key: String in edits:
		var ops: Variant = edits[key]
		if not (ops is Array) or not ops_leave_road(ops):
			continue
		var parts := key.split(",")
		if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
			out.append(Vector2i(int(parts[0]), int(parts[1])))
	return out

## The line segments joining road tiles that touch (east and south neighbours, so each pair once, plus the two
## diagonals so a strip laid across a corner stays connected), as `[from, to]` pairs of world XZ tile centres.
static func segments(tiles: Array, tile_size: float = VoxelConsts.TILE_SIZE) -> Array:
	var set := {}
	for t: Vector2i in tiles:
		set[t] = true
	var out: Array = []
	for t: Vector2i in tiles:
		for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, -1)]:
			if set.has(t + d):
				out.append([centre(t, tile_size), centre(t + d, tile_size)])
	return out

## A tile with no road neighbour still shows, as a zero-length segment (a dot).
static func lone_tiles(tiles: Array) -> Array:
	var set := {}
	for t: Vector2i in tiles:
		set[t] = true
	var out: Array = []
	for t: Vector2i in tiles:
		var alone := true
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				if (dx != 0 or dz != 0) and set.has(t + Vector2i(dx, dz)):
					alone = false
		if alone:
			out.append(t)
	return out

static func centre(tile: Vector2i, tile_size: float = VoxelConsts.TILE_SIZE) -> Vector2:
	return (Vector2(tile) + Vector2(0.5, 0.5)) * tile_size

## The segments of the roads within `radius_m` (Chebyshev, world metres) of `centre_xz`, for drawing: `[from, to]` pairs
## of world XZ. `lone` tiles come out as `[p, p]`.
static func segments_near(edits: Dictionary, centre_xz: Vector2, radius_m: float) -> Array:
	var near: Array = []
	var lo := centre_xz - Vector2(radius_m, radius_m)
	var hi := centre_xz + Vector2(radius_m, radius_m)
	for t: Vector2i in road_tiles(edits):
		var c := centre(t)
		if c.x >= lo.x and c.x <= hi.x and c.y >= lo.y and c.y <= hi.y:
			near.append(t)
	var out := segments(near)
	for t: Vector2i in lone_tiles(near):
		var c := centre(t)
		out.append([c, c])
	return out
