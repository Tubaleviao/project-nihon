extends RefCounted
## Phase 324 — the smooth ground's height at an exact point, from the voxel columns alone (no mesh, no scene):
## what a dedicated host, which draws nothing, reads to stand a creature on the surface a client draws.
##
## Natural ground is drawn by surface nets (`VoxelSmooth`), which is local: the triangles over one tile depend
## only on the columns within `VoxelSmooth.PAD` tiles of the cells beside it. So the triangles over a block of
## `BLOCK` × `BLOCK` tiles are those of a patch one tile wider each side (`VoxelSmooth.mesh_patch`, its padding read
## from the same runs), exactly the ones a full-detail chunk draws there, on flat ground, slopes and chunk borders
## alike (past the reach ring, coarse and LOD chunks only approximate this ground). A tile's column top (`get_voxel_height_at`) is where the mesh stands only at the tile's centre: on
## a slope the drawn surface over the uphill half of the tile is higher, and a body at the column top is drawn
## inside the ground.
##
## A block is meshed at once (about the cost of a few single-tile patches) because a walking creature crosses
## a tile every quarter second; the caller keeps the result (`CreatureSurface`).
##
## Pure and static: `runs_fn` is `(tile: Vector2i) -> Array`, the tile's resolved runs (`VoxelSlice.get_runs_at_tile`).

const VoxelSmooth := preload("res://src/terrain/voxel_smooth.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

const TILE := VoxelConsts.TILE_SIZE
## Tiles a block side. A chunk side (64) is a multiple, so a block lies in one chunk.
const BLOCK := 8
## A triangle whose xz footprint is smaller than this (m²) is upright (a wall or a cliff face): never a floor.
const MIN_AREA := 1e-6
## Slack (m) on the barycentric test, so a point on a shared edge is under at least one triangle.
const EDGE_EPS := 1e-4

## The block holding `tile`.
static func block_of(tile: Vector2i) -> Vector2i:
	return Vector2i(floori(float(tile.x) / BLOCK), floori(float(tile.y) / BLOCK))

## The index of `tile` in its block's lists (`block_ground`).
static func index_in_block(tile: Vector2i) -> int:
	var b := block_of(tile)
	return (tile.y - b.y * BLOCK) * BLOCK + (tile.x - b.x * BLOCK)

## The drawn ground of `block`: `tris`, per tile (row-major, `index_in_block`), its triangles as a flat list of
## vertex triples in tile-local metres (x and z from the tile's min corner, y the world height; upright ones left
## out), and `placed`, per tile, 1 when the tile's highest run is a placed block (drawn square, not by this mesh).
static func block_ground(runs_fn: Callable, block: Vector2i) -> Dictionary:
	var cells := BLOCK + 2   # the block and one tile each side, so every triangle reaching into it is built
	var span := cells + 2 * VoxelSmooth.PAD
	var base := block * BLOCK - Vector2i(1 + VoxelSmooth.PAD, 1 + VoxelSmooth.PAD)
	var cols: Array = []
	cols.resize(span * span)
	var placed := PackedByteArray()
	placed.resize(BLOCK * BLOCK)
	for z in range(span):
		for x in range(span):
			var runs: Array = runs_fn.call(base + Vector2i(x, z))
			cols[z * span + x] = runs
			var ix := x - 1 - VoxelSmooth.PAD
			var iz := z - 1 - VoxelSmooth.PAD
			if ix >= 0 and ix < BLOCK and iz >= 0 and iz < BLOCK and not runs.is_empty():
				placed[iz * BLOCK + ix] = 1 if str((runs[-1] as Dictionary).get("material", "")) != "" else 0
	var mesh := VoxelSmooth.mesh_patch(cols, cells)
	var verts: PackedVector3Array = mesh["vertices"]
	var idx: PackedInt32Array = mesh["indices"]
	var tris: Array = []
	tris.resize(BLOCK * BLOCK)
	for i in range(BLOCK * BLOCK):
		tris[i] = PackedVector3Array()
	for i in range(0, idx.size() - 2, 3):
		var a := verts[idx[i]]
		var b := verts[idx[i + 1]]
		var c := verts[idx[i + 2]]
		if absf(_cross2(Vector2(b.x - a.x, b.z - a.z), Vector2(c.x - a.x, c.z - a.z))) * 0.5 < MIN_AREA:
			continue
		# Patch tile k spans [k·TILE, (k+1)·TILE]; block tile i is patch tile i + 1.
		var x0 := maxi(floori(minf(a.x, minf(b.x, c.x)) / TILE) - 1, 0)
		var x1 := mini(floori(maxf(a.x, maxf(b.x, c.x)) / TILE) - 1, BLOCK - 1)
		var z0 := maxi(floori(minf(a.z, minf(b.z, c.z)) / TILE) - 1, 0)
		var z1 := mini(floori(maxf(a.z, maxf(b.z, c.z)) / TILE) - 1, BLOCK - 1)
		for tz in range(z0, z1 + 1):
			for tx in range(x0, x1 + 1):
				var off := Vector3((tx + 1) * TILE, 0.0, (tz + 1) * TILE)
				var list: PackedVector3Array = tris[tz * BLOCK + tx]
				list.append(a - off)
				list.append(b - off)
				list.append(c - off)
				tris[tz * BLOCK + tx] = list   # a packed array is a value: store the grown copy
	return { "tris": tris, "placed": placed }

## The drawn triangles over `tile` alone (see `block_ground`).
static func tile_triangles(runs_fn: Callable, tile: Vector2i) -> PackedVector3Array:
	return (block_ground(runs_fn, block_of(tile))["tris"] as Array)[index_in_block(tile)]

## The highest drawn surface over tile-local `at` (metres from the tile's corner) among `tris`; NAN when none
## lies under it.
static func height_on(tris: PackedVector3Array, at: Vector2) -> float:
	var best := -INF
	for i in range(0, tris.size() - 2, 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ac := Vector2(c.x - a.x, c.z - a.z)
		var det := _cross2(ab, ac)
		if absf(det) < MIN_AREA * 2.0:
			continue
		var ap := at - Vector2(a.x, a.z)
		var u := _cross2(ap, ac) / det
		var v := _cross2(ab, ap) / det
		if u < -EDGE_EPS or v < -EDGE_EPS or u + v > 1.0 + EDGE_EPS:
			continue
		best = maxf(best, a.y + u * (b.y - a.y) + v * (c.y - a.y))
	return best if best > -INF else NAN

## The drawn height at `frac` metres into `tile` (each in [0, TILE)).
static func height_in_tile(runs_fn: Callable, tile: Vector2i, frac: Vector2) -> float:
	return height_on(tile_triangles(runs_fn, tile), frac)

static func _cross2(p: Vector2, q: Vector2) -> float:
	return p.x * q.y - p.y * q.x
