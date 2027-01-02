extends RefCounted
## Build pieces (Phase 402) — the fabric's `BuildPieces` table and the pure geometry of a piece: which cells a wall, a
## doorway, a floor or a roof fills on given ground, and where one snaps to for an aimed point. No world, no pack: the
## ground is read through `runs_at: Callable(Vector2i) -> Array` (`VoxelSlice.get_runs_at_tile`), so the ghost, the
## host and a test ask the same functions.
##
## A piece is a box `width` tiles across, `depth` tiles deep and `steps` slabs high, centred on its ANCHOR tile and
## turned in quarter turns. The anchor's height is the bottom of the piece on level ground, in whole slabs. A piece
## with `fillDown` (a wall) starts each of its columns on the ground there, at most `fillDown` slabs under or over the
## anchor, so no gap is left; its top is level. An `opening` leaves its columns free up to `steps`.

const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

const BLOCK := "block"
const TILE := VoxelConsts.TILE_SIZE
const STEP := VoxelConsts.STEP_HEIGHT
## Slabs a wall may start under its highest ground to line its top up with the wall it joins.
const ALIGN_DOWN := 4
## Slabs up and down from the aimed height a piece's ground is looked for.
const SNAP_BAND := 8
const NO_SURFACE := -(1 << 30)

static func table() -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("BuildPieces", null)
	var v: Variant = res.get("pieces") if res != null else null
	return v if v is Dictionary else {}

static func ids() -> Array:
	return table().keys()

static func piece(id: String) -> Dictionary:
	var v: Variant = table().get(id, {})
	return v if v is Dictionary else {}

static func kind_of(id: String) -> String:
	return str(piece(id).get("kind", ""))

static func number(key: String, fallback: int) -> int:
	var res: Resource = GameData.WORLD_SYSTEMS.get("BuildPieces", null)
	var v: Variant = res.get(key) if res != null else null
	return int(v) if v is int or v is float else fallback

static func max_cells() -> int:
	return number("maxCells", 128)

static func min_gap_ms() -> int:
	return number("minGapMs", 150)

## The piece after `id` in the table's order.
static func next(id: String) -> String:
	var all := ids()
	return BLOCK if all.is_empty() else str(all[(all.find(id) + 1) % all.size()])

## `v` turned `rotation` quarter turns.
static func turned(v: Vector2i, rotation: int) -> Vector2i:
	match rotation:
		1: return Vector2i(-v.y, v.x)
		2: return -v
		3: return Vector2i(v.y, -v.x)
	return v

## The columns of piece `p` turned `rotation`: `[[offset from the anchor tile, slabs left open at the bottom], ...]`.
static func footprint(p: Dictionary, rotation: int) -> Array:
	var out: Array = []
	var w := int(p.get("width", 0))
	var d := int(p.get("depth", 0))
	var hole: Dictionary = p.get("opening", {})
	for x in w:
		var open := int(hole["steps"]) if not hole.is_empty() and x >= int(hole["from"]) and x < int(hole["from"]) + int(hole["width"]) else 0
		for z in d:
			out.append([turned(Vector2i(x - w / 2, z - d / 2), rotation), open])
	return out

static func steps_of(y: float) -> int:
	return roundi(y / STEP)

## The slab of height `y`: the one it lies in, or the one that starts there.
static func cell_of(y: float) -> int:
	return floori(y / STEP + 0.0001)

## The highest surface (a run's top, in slabs) within `band` slabs of `k` in `runs`, or NO_SURFACE.
static func surface_near(runs: Array, k: int, band: int) -> int:
	var best := NO_SURFACE
	for run: Dictionary in runs:
		var top := steps_of(float(run["top"]))
		if absi(top - k) <= band:
			best = maxi(best, top)
	return best

## The highest surface at or under slab height `k`, or NO_SURFACE.
static func surface_under(runs: Array, k: int) -> int:
	var best := NO_SURFACE
	for run: Dictionary in runs:
		var top := steps_of(float(run["top"]))
		if top <= k:
			best = maxi(best, top)
	return best

## The spans piece `p` fills with its anchor at `tile`, `k` slabs up: `{ reason, spans: [[tile, bottom slab, slabs]] }`.
## `reason` is "too_uneven" when a column's ground is out of a wall's reach (its spans are still drawn from the anchor).
static func spans(p: Dictionary, tile: Vector2i, k: int, rotation: int, runs_at: Callable) -> Dictionary:
	var fill := int(p.get("fillDown", 0))
	var top := k + int(p.get("steps", 0))
	var reason := ""
	var out: Array = []
	for col: Array in footprint(p, rotation):
		var at: Vector2i = tile + (col[0] as Vector2i)
		var open := int(col[1])
		var from := k + open
		if fill > 0 and open == 0:
			var ground := surface_near(runs_at.call(at), k, fill)
			if ground == NO_SURFACE:
				reason = "too_uneven"
			else:
				from = ground
		if top > from:
			out.append([at, from, top - from])
	return { "reason": reason, "spans": out }

## Slabs in `spans`.
static func count(list: Array) -> int:
	var n := 0
	for sp: Array in list:
		n += int(sp[2])
	return n

## Where piece `id` goes for an aimed face: `{ tile, k }`. `tile` is the aimed block's tile, `normal` its face.
## A top face takes the piece on it. A side face takes it beside the block, slid out so it does not reach into it: a
## wall from the ground there, a floor from the height aimed at, a roof from the top of the wall, one column on it.
static func snap(id: String, rotation: int, tile: Vector2i, y: float, normal: Vector3, runs_at: Callable) -> Dictionary:
	var p := piece(id)
	var kind := str(p.get("kind", ""))
	var cols := footprint(p, rotation)
	var side := normal.y <= 0.5 and normal.y >= -0.5
	var k := steps_of(y) if normal.y > 0.5 else cell_of(y)
	if not side:
		if normal.y < -0.5 and kind != "wall":
			return { "tile": tile, "k": k }   # under a ceiling: at the height aimed at
		if kind == "roof":
			return { "tile": tile, "k": k }
		return { "tile": tile, "k": _base(p, cols, tile, k, runs_at) }
	var n := Vector2i(int(signf(normal.x)), 0) if absf(normal.x) >= absf(normal.z) else Vector2i(0, int(signf(normal.z)))
	var nearest := 1 << 20
	for col: Array in cols:
		nearest = mini(nearest, (col[0] as Vector2i).x * n.x + (col[0] as Vector2i).y * n.y)
	if kind == "roof":
		for run: Dictionary in runs_at.call(tile):
			if steps_of(float(run["bottom"])) <= k and steps_of(float(run["top"])) > k:
				k = steps_of(float(run["top"]))
				break
		return { "tile": tile - n * nearest, "k": k }
	var at := tile + n * (1 - nearest)
	if kind == "wall":
		var ground := surface_under(runs_at.call(tile + n), k)
		return { "tile": at, "k": _base(p, cols, at, ground if ground != NO_SURFACE else k, runs_at) }
	return { "tile": at, "k": k }

## The anchor height of a piece on ground near `k`: its highest ground, so nothing is buried. A wall beside another
## takes the height that levels their tops when that is in reach, so a roof lies on both.
static func _base(p: Dictionary, cols: Array, tile: Vector2i, k: int, runs_at: Callable) -> int:
	var fill := int(p.get("fillDown", 0))
	var band := maxi(fill, SNAP_BAND)
	var hi := NO_SURFACE
	var lo := 1 << 30
	for col: Array in cols:
		var g := surface_near(runs_at.call(tile + (col[0] as Vector2i)), k, band)
		if g != NO_SURFACE:
			hi = maxi(hi, g)
			lo = mini(lo, g)
	if hi == NO_SURFACE:
		return k
	if fill == 0:
		return hi
	var down := 0 if p.has("opening") else ALIGN_DOWN
	var best := hi
	var gap := 1 << 30
	for t: Vector2i in _ring(cols, tile):
		for run: Dictionary in runs_at.call(t):
			if str(run.get("material", "")) == "":
				continue
			var want := steps_of(float(run["top"])) - int(p["steps"])
			if want >= hi - down and want - lo <= fill and absi(want - hi) < gap:
				gap = absi(want - hi)
				best = want
	return best

## The tiles round a footprint, its corners included.
static func _ring(cols: Array, tile: Vector2i) -> Array:
	var own := {}
	for col: Array in cols:
		own[tile + (col[0] as Vector2i)] = true
	var out := {}
	for t: Vector2i in own:
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var at := t + Vector2i(dx, dz)
				if not own.has(at):
					out[at] = true
	return out.keys()
