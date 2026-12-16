extends Node3D
## Phase 51 — distant terrain: a coarse heightmap ring outside the voxel window, so coastlines and
## mountains are visible from afar. RENDER-ONLY: the mesh carries no collision body (the voxel
## window is the only ground a body can touch), and it leaves a hole where the voxel window is.
##
## The ring covers `RING_FACTOR` times the voxel window's half-extent around a centre, sampled from
## `WorldShape` (the large-scale shape: no detail noise, no edits) on a GRID × GRID lattice and
## re-centred whenever the player moves a whole cell.
##
## Phase 164 — outside that square the lattice turns polar: `POLAR_RINGS` rings of cells whose radial
## step grows geometrically with distance, out to a circle of `outer_radius_for` (at least the horizon
## for the camera's highest eye), so the silhouette is the curved ground and never a mesh corner. The
## innermost polar ring is the square's own boundary row, so the two meet without a crack. The ring is
## drawn with `Horizon.curvature_material`, which lowers every vertex by the planet's curvature drop.

const WorldShape := preload("res://src/terrain/world_shape.gd")
const TerrainSliceScript := preload("res://src/terrain/terrain_slice.gd")
const VoxelSliceScript := preload("res://src/terrain/voxel_slice.gd")
const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const TickProbe := preload("res://src/core/tick_probe.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const Horizon := preload("res://src/terrain/horizon.gd")
const DistantPaint := preload("res://src/terrain/distant_paint.gd")
const ClimateField := preload("res://src/terrain/climate_field.gd")
const CHUNK_METERS := 32.0   # TerrainSlice.CHUNK_SIZE * TILE_SIZE
const RING_FACTOR := 10      ## the ring reaches this many times the voxel window's extent
const GRID := 64             ## cells per side of the ring's lattice
const LAND_COLOR := DistantPaint.LAND_COLOR
const ROCK_COLOR := DistantPaint.ROCK_COLOR
const SNOW_COLOR := DistantPaint.SNOW_COLOR
const SEA_FLOOR_COLOR := DistantPaint.SEA_FLOOR_COLOR
const RING_DROP := 0.5       ## land is drawn this far below the shape + detail height
const EDGE_STEP := 2.0       ## ring vertices are this far apart along the window's edge
const SKIRT_DEPTH := 12.0    ## the wall at the window's edge drops this far below the ring there
## Phase 164 — polar rings outside the square lattice (the boundary row of the square is ring 0).
const POLAR_RINGS := 36
## The highest the camera's eye rises above the ground: `PlayerSlice.camera_eye_height` at the widest
## zoom and the steepest pitch is about 25.2 m (asserted by the suite).
const EYE_HEIGHT_MAX := 26.0
const HORIZON_MARGIN := 1.1  ## the outer radius reaches this far past the horizon of `EYE_HEIGHT_MAX`
## A render layer only the ring is on (besides layer 1), so a camera can draw the ring alone (the
## playtest bot's horizon step reads its silhouette that way).
const RING_RENDER_LAYER := 1 << 19
## Phase 243 — the ring's square half-extent round an LOD hole, as a multiple of the hole's half-extent plus its
## offset from the viewer (`lod_ring_half`).
const LOD_HOLE_MARGIN := 1.25

var world_seed: int = 0
var circumference_m: float = 40000.0 * 1000.0
## Half-extent of the voxel window in metres, and the ring's own.
var window_half_m: float = 0.0
var ring_half_m: float = 0.0
## Phase 164 — radius of the ring's outer circle (`outer_radius_for`), set by `rebuild`.
var outer_radius_m: float = 0.0
var _mesh_inst: MeshInstance3D = null
## Phase 165 — the bands outside the ring (`distant_bands.gd`), made by `make_bands`; `rebuild` keeps them
## centred. Null in an isolated ring (the suite's), which draws only the ring.
var bands: Node3D = null

## Phase 120 — one build request: what the ring is built for (compared by `rebuild` to decide whether
## anything changed) and the arguments the worker is handed, including the snapshot of recorded land.
class Request extends RefCounted:
	var world_seed := 0
	var radius := -1
	var circ := -1.0
	var origin := Vector2i(-999999, -999999)
	var window := Vector2(INF, INF)
	var records_rev := -1
	var window_rev := 0   # ChunkRecords.window_revision when this request was made
	var hole := Rect2()   # Phase 243 — the LOD hole it was asked for (empty: the window)
	var half := 0.0       # the square's half-extent
	var args: Dictionary = {}

	func same_target(o: Vector2i, win: Vector2, rad: int, sd: int, c: float, h: Rect2 = Rect2(), hm: float = 0.0) -> bool:
		return origin == o and window == win and radius == rad and world_seed == sd and circ == c \
			and hole == h and half == hm

## Phase 120 — the whole request lifecycle in one record (it replaces `_built_*`, `_task_args`,
## `_queued` and `_discarded`): `built` is the newest accepted request (what the mesh is, or will be,
## for), `running` the one the worker holds, `queued` a newer one that arrived meanwhile, and
## `discarded` the one `_exit_tree` set aside so `_enter_tree` can start it again on a reparent.
class RequestState extends RefCounted:
	var built: Request = null
	var running: Request = null
	var queued: Request = null
	var discarded: Request = null

var _req := RequestState.new()

## Phase 68 — the lattice build runs on a `WorkerThreadPool` task; the main thread only swaps the
## finished mesh in. `_task` is the task id in flight (-1 when idle); the task writes its mesh to
## its `BuildControl`, read after `wait_for_task_completion`.
var _task := -1

## Phase 83 — shared between the main thread and a build's worker: the main thread raises `aborted`
## (leaving the tree), the worker checks it before each row and returns no mesh. `rows` counts the
## rows the worker has started, which is what the suite reads to bound the teardown.
class BuildControl extends RefCounted:
	var aborted := false
	var rows := 0
	var mesh: ArrayMesh = null   ## the worker's result, read after `wait_for_task_completion`

var _control: BuildControl = null

## Phase 77 — build counters, read by the suite: requests accepted by `rebuild`, builds whose mesh
## was swapped in, and builds dropped because a newer request superseded them.
var rebuilds_requested := 0
var rebuilds_completed := 0
var rebuilds_dropped := 0
## Phase 96/120 — worker tasks started. Invariant: `builds_started == rebuilds_requested -
## rebuilds_dropped + restarts`, where `restarts` counts the starts that were not a fresh request (a
## queued request begun by `poll`, a discarded one begun by `_enter_tree`).
var builds_started := 0
var restarts := 0

## Phase 120 — a records change alone (not a centre move) rebuilds the ring at most this often.
var record_debounce_ms := 500
var _last_start_ms := -1000000

## Phase 63: the scene-origin offset a client rebase has applied (see `shift_scene`).
const SceneOffset := preload("res://src/core/scene_offset.gd")
var _origin: SceneOffset = SceneOffset.new()

## Shift every ring node by `shift`; its world position is unchanged.
func shift_scene(shift: Vector3) -> void:
	_origin.value += shift
	if _mesh_inst != null:
		_mesh_inst.position += shift
	for fill in _fills.values():
		(fill as MeshInstance3D).position += shift

func scene_offset() -> Vector3:
	return _origin.value

## Phase 191 — the ring leaves a hole where the voxel window is, so a window chunk not built yet showed
## the sky. `set_unbuilt` keeps one coarse patch (`FILL_CELLS`² quads of the same ground) under each such
## chunk, dropped the frame the voxel mesh attaches, so the player sees coarse ground and never a hole.
## A patch sits `RING_DROP` below the voxel ground, so a built chunk always draws over it.
const FILL_CELLS := 8
const FILL_PER_CALL := 3   ## patches built per `set_unbuilt` call (each samples (FILL_CELLS+1)² heights)
## Phase 183 — main-thread µs a frame's `rebuild` may spend making patches, past the first: a patch is
## ~1–2.5 ms, so three in one frame were a 3–7 ms spike every time the window moved.
const FILL_BUDGET_USEC := 1000
var _fills: Dictionary = {}   ## Vector2i chunk -> MeshInstance3D
## Patch meshes are built on `WorkerThreadPool` tasks (the default): a patch's (FILL_CELLS+1)² generator reads cost
## 2–4 ms of the main thread on every frame that made one, the worst frames of a step that starts after a teleport.
## The main thread only makes the mesh from the worker's arrays, so a patch stands a frame or two after its chunk
## is listed. False builds each one in the call, as before (the suite's pacing tests).
var fills_on_workers := true
## Vector2i chunk -> FillJob in flight (at most FILL_PER_CALL).
var _fill_jobs: Dictionary = {}

## One patch build on a worker: the inputs are copied in before it starts, `arrays` is written by the worker
## and read only after `wait_for_task_completion`.
class FillJob extends RefCounted:
	var task := -1
	var seed_v := 0   ## the world the patch was built for: a restream meanwhile drops it
	var arrays: Array = []   ## the surface arrays; the mesh itself is made on the main thread (`fill_mesh_of`)

## Phase 194 — the inputs `rebuild` last made patches for, and whether it left some unmade.
var _unbuilt_key: Array = []
var _fills_owed := false
## Phase 243 — the request the drawn mesh was built for.
var _drawn_req: Request = null
## Phase 194 — what `rebuild` last asked the bands for.
var _bands_key: Array = []

## Keep a patch under exactly the chunks in `chunks` (the unbuilt ones of the voxel window). Patches of
## chunks no longer listed are freed at once; at most `FILL_PER_CALL` new ones are made per call, nearest
## to `near` first, and with `budget_usec` > 0 no more once that much time went on them (one always is).
## Returns the number of patches standing.
func set_unbuilt(chunks: Array, near: Vector2i = Vector2i.ZERO, budget_usec: int = 0) -> int:
	var want: Dictionary = {}
	for c in chunks:
		want[c] = true
	for c in _fills.keys():
		if not want.has(c):
			(_fills[c] as MeshInstance3D).free()
			_fills.erase(c)
	if fills_on_workers:
		_harvest_fill_jobs(want, false)
	var fresh: Array = []
	for c in want:
		if not _fills.has(c) and not _fill_jobs.has(c):
			fresh.append(c)
	fresh.sort_custom(func(a, b): return (a - near).length_squared() < (b - near).length_squared())
	var made := 0
	var t0 := Time.get_ticks_usec()
	for c: Vector2i in fresh:
		if fills_on_workers:
			if _fill_jobs.size() >= FILL_PER_CALL:
				break
			_start_fill_job(c)
			continue
		if made >= FILL_PER_CALL or (made > 0 and budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec):
			break
		made += 1
		_attach_fill(c, build_fill_mesh(world_seed, circumference_m, c, _fill_snap(c)))
	return _fills.size()

## True while a patch build is in flight on a worker.
func fills_pending() -> bool:
	return not _fill_jobs.is_empty()

## The recorded corners a patch for `chunk` reads (taken on the main thread: the records change there).
func _fill_snap(chunk: Vector2i) -> Dictionary:
	if ChunkRecords.is_empty():
		return {}
	return ChunkRecords.snapshot_near(chunk, 1, TerrainSliceScript.circumference_chunks())

func _attach_fill(chunk: Vector2i, mesh: ArrayMesh) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Fill_%d_%d" % [chunk.x, chunk.y]
	mi.mesh = mesh
	mi.material_override = Horizon.curvature_material(circumference_m)
	mi.layers = 1 | RING_RENDER_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = _origin.value
	add_child(mi)
	_fills[chunk] = mi

func _start_fill_job(chunk: Vector2i) -> void:
	# Everything a patch reads from the fabric is snapshotted here, on the main thread, never first on a worker:
	# the world shape and polar caches (as `rebuild` does), the biome envelopes `biome_at` picks from (TerrainSlice
	# warms them in `_ready`; a ring without one would paint a worker's patch from an empty table) and the layer table.
	WorldShape.warm()
	TerrainSliceScript.warm_polar_caches()
	ClimateField.warm()
	DistantPaint.TerrainWeights.table()
	var job := FillJob.new()
	job.seed_v = world_seed
	# A static function handed plain values (see `_start`): a task bound to this node would lock it.
	job.task = WorkerThreadPool.add_task(Callable(get_script(), "_fill_job").bind(job, world_seed, circumference_m, chunk, _fill_snap(chunk)))
	_fill_jobs[chunk] = job

static func _fill_job(job: FillJob, seed_v: int, w: float, chunk: Vector2i, snap: Dictionary) -> void:
	job.arrays = build_fill_arrays(seed_v, w, chunk, snap)

## Attach every finished patch whose chunk is still in `want` (a chunk built meanwhile drops its result).
## With `block`, waits for the builds still running first; `want` null keeps none (teardown).
func _harvest_fill_jobs(want: Variant, block: bool) -> void:
	for c: Vector2i in _fill_jobs.keys():
		var job: FillJob = _fill_jobs[c]
		if not block and not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		_fill_jobs.erase(c)
		if want is Dictionary and (want as Dictionary).has(c) and not _fills.has(c) and not job.arrays.is_empty() and job.seed_v == world_seed:
			_attach_fill(c, fill_mesh_of(job.arrays))

## True when a patch stands under `chunk`.
func covers_chunk(chunk: Vector2i) -> bool:
	return _fills.has(chunk)

func fill_count() -> int:
	return _fills.size()

## #801: the ground slope (degrees) at lattice point (i, j) of an `n`×`n` height lattice with `cell` metres between
## points: a central difference inside, a one-sided one on the edge (the divisor is the points' real distance), so a
## plane of gradient g reads atan(g) everywhere. It replaced a forward difference at `SLOPE_STEP`; the colours at the
## slope thresholds moved slightly, which is intended.
static func lattice_slope_deg(heights: PackedFloat32Array, n: int, cell: float, i: int, j: int) -> float:
	var h := heights[j * n + i]
	var gx := (heights[j * n + mini(i + 1, n - 1)] - heights[j * n + maxi(i - 1, 0)]) / (cell * float(mini(i + 1, n - 1) - maxi(i - 1, 0)))
	var gz := (heights[mini(j + 1, n - 1) * n + i] - heights[maxi(j - 1, 0) * n + i]) / (cell * float(mini(j + 1, n - 1) - maxi(j - 1, 0)))
	return DistantPaint.slope_deg(h, h + gx * DistantPaint.SLOPE_STEP, h + gz * DistantPaint.SLOPE_STEP)

## The patch for `chunk`: `FILL_CELLS`² quads over its 32 m square, heights as the ring's (`ground_at`).
static func build_fill_mesh(seed_v: int, w: float, chunk: Vector2i, snap: Dictionary = {}) -> ArrayMesh:
	return fill_mesh_of(build_fill_arrays(seed_v, w, chunk, snap))

## The patch's surface arrays (pure data: safe on a worker, where no mesh is made; see `fill_mesh_of`).
static func build_fill_arrays(seed_v: int, w: float, chunk: Vector2i, snap: Dictionary = {}) -> Array:
	var noise := FastNoiseLite.new()
	TerrainSliceScript.configure_noise(noise, seed_v)
	var sea := WorldShape.sea_level()
	var cell := CHUNK_METERS / float(FILL_CELLS)
	var x0 := float(chunk.x) * CHUNK_METERS
	var z0 := float(chunk.y) * CHUNK_METERS
	var n := FILL_CELLS + 1
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in n:
		for i in n:
			heights[j * n + i] = ground_at(noise, seed_v, x0 + float(i) * cell, z0 + float(j) * cell, w, snap)
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var painter := _painter(noise, seed_v, w, snap, sea)
	# A patch is made on the main thread: its slope comes from the lattice just read rather than from two more
	# generator reads a vertex (which made a patch ~7.5 ms and the walk's worst frames over budget).
	for j in n:
		for i in n:
			var h := heights[j * n + i]
			painter.prime(x0 + float(i) * cell, z0 + float(j) * cell, h, lattice_slope_deg(heights, n, cell, i, j))
	for j in FILL_CELLS:
		for i in FILL_CELLS:
			_add_quad(vertices, colors, normals, indices, sea, painter,
				x0 + float(i) * cell, z0 + float(j) * cell, x0 + float(i + 1) * cell, z0 + float(j + 1) * cell,
				heights[j * n + i], heights[j * n + i + 1], heights[(j + 1) * n + i + 1], heights[(j + 1) * n + i])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays

## A patch's mesh from `build_fill_arrays`. Main thread: the rendering server's mesh is made here, never on a worker.
static func fill_mesh_of(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## Phase 120 — the ring a fold carries across (see `VoxelSlice.detach_standins`): taken out of the
## slice so the fold's rebase does not move it, it keeps drawing until the next ring is swapped in.
var _standin: MeshInstance3D = null

## Hand over the current ring mesh (null when none) for the caller to carry; `_swap_in` frees it.
func detach_ring() -> Node3D:
	if _mesh_inst == null:
		return _standin
	if _standin != null:
		_standin.queue_free()
	_standin = _mesh_inst
	_mesh_inst = null
	return _standin

## Phase 165 — make the bands as a child of `parent` (a sibling of the ring: the ring's own children stay
## its mesh) and return them, so the caller can rebase them with the ring.
func make_bands(parent: Node) -> Node3D:
	bands = load("res://src/terrain/distant_bands.gd").new()
	bands.name = "DistantBands"
	bands.circumference_m = circumference_m
	parent.add_child(bands)
	return bands

## Phase 165 — how far the picture reaches: the bands' outer radius, else the ring's own.
func reach_m() -> float:
	return maxf(outer_radius_m, bands.outer_radius_m) if bands != null else outer_radius_m

## Ring half-extent in metres for a voxel window of `radius_chunks` (Chebyshev radius).
## Phase 243 — the LOD hole the drawn mesh cuts (world metres; empty: the window, or nothing drawn yet).
## `LodTerrain` swaps a moved set of rings in once this is its new outer box.
func drawn_hole() -> Rect2:
	return _drawn_req.hole if _drawn_req != null and _mesh_inst != null else Rect2()

## Phase 243 — the square's half-extent round LOD hole `hole` for a viewer at `center`: the square is
## centred on the viewer's lattice cell but the hole on the LOD box, which can sit off the viewer by most
## of its half-width, so the square takes LOD_HOLE_MARGIN times the hole plus that offset. The offset is
## rounded up to an eighth of the hole, so walking across the box resizes the square a few times, not
## every frame; LOD_HOLE_MARGIN's quarter covers the lattice cell the centre snaps by.
static func lod_ring_half(hole: Rect2, center: Vector2) -> float:
	var h := hole.size.x * 0.5
	if h <= 0.0:
		return 0.0
	var off := (hole.get_center() - center).abs()
	var step := h / 8.0
	var drift := ceilf(maxf(off.x, off.y) / step) * step
	return (h + drift) * LOD_HOLE_MARGIN

static func ring_half_extent(radius_chunks: int) -> float:
	return float(RING_FACTOR) * (float(radius_chunks) + 0.5) * CHUNK_METERS

## Phase 164 — the outer circle's radius for a square lattice of half-extent `half_m`: at least
## `HORIZON_MARGIN` × the horizon of `EYE_HEIGHT_MAX` on a planet of `circumference_m`, and clear of the
## square's corners by one square cell.
static func outer_radius_for(half_m: float, circumference_m: float = -1.0) -> float:
	var corner := half_m * sqrt(2.0) + half_m * 2.0 / float(GRID)
	return maxf(Horizon.horizon_distance(EYE_HEIGHT_MAX, circumference_m) * HORIZON_MARGIN, corner * 1.25)

## Phase 164 — radius of the first polar ring past the square (ring 0 is the square's boundary).
static func first_polar_radius(half_m: float) -> float:
	return half_m * sqrt(2.0) + half_m * 2.0 / float(GRID)

## Phase 164 — rows a full build visits (the `BuildControl.rows` of an unaborted build): the square's
## height rows, its cell rows and one per polar ring.
static func build_rows() -> int:
	return 2 * GRID + 1 + POLAR_RINGS

## Colour of the distant ground at altitude `alt` above sea level, whitened toward the polar ice at
## world Z `z` as the voxel ground is (`VoxelSlice.icy`).
static func color_for(alt: float, z: float = 0.0) -> Color:
	return VoxelSliceScript.icy(_altitude_color(alt), z)

static func _altitude_color(alt: float) -> Color:
	if alt < 0.0:
		return SEA_FLOOR_COLOR
	if alt > 300.0:
		return SNOW_COLOR
	if alt > 150.0:
		return ROCK_COLOR
	return LAND_COLOR

static func _painter(noise: FastNoiseLite, seed_v: int, w: float, snap: Dictionary, sea: float) -> DistantPaint:
	return DistantPaint.new(func(x: float, z: float) -> float: return ground_at(noise, seed_v, x, z, w, snap), snap, sea)

## Request the ring around world XZ `center` for a voxel window of `radius_chunks`. Returns true
## when a build was started or queued (the centre moved a whole cell, or first call); the finished
## mesh is swapped in by `poll` (called every frame from `_process`).
## Phase 191 — `chunks` (the chunk manager) also keeps a patch under each unbuilt chunk of its window.
##
## Phase 243 — with LOD rings, `hole` (the outer LOD box in world metres, square) is the ring's hole
## instead of the window, and the square grows to LOD_HOLE_MARGIN times the hole when the hole needs it.
func rebuild(center: Vector2, radius_chunks: int, chunks: Node = null, hole: Rect2 = Rect2()) -> bool:
	if chunks != null:
		# Phase 194 (#512) — the window's unbuilt list (string keys, a dict per call) is read only when it can
		# have changed, or while patches are still owed to it (`set_unbuilt` makes a few a call).
		var key: Array = chunks.unbuilt_window_key()
		if key != _unbuilt_key or _fills_owed:
			_unbuilt_key = key
			TickProbe.begin("distant_fills")   # Phase 183 — the playtest profiler's view of the fill patches
			var unbuilt: Array = chunks.unbuilt_window_chunks()
			# A patch in flight on a worker keeps the list read, so the next frame attaches it.
			_fills_owed = set_unbuilt(unbuilt, chunks.player_chunk(), FILL_BUDGET_USEC) < unbuilt.size() or fills_pending()
			TickProbe.end()
	var lod_hole := hole.size.x > 0.0
	window_half_m = hole.size.x * 0.5 if lod_hole else (float(radius_chunks) + 0.5) * CHUNK_METERS
	# The square grows only as far as the hole needs (a quarter past it), so the polar rings and the bands
	# past it keep the shape they have round a window.
	ring_half_m = maxf(ring_half_extent(radius_chunks), lod_ring_half(hole, center) if lod_hole else 0.0)
	outer_radius_m = outer_radius_for(ring_half_m, circumference_m)
	if bands != null:
		# Phase 194 (#444) — every band's lattice is a power-of-two multiple of band 0's, so the bands can only
		# want a new build when band 0's cell, the ring, the seed or the world changed.
		var cell0: float = bands.CELL_0
		var bands_key := [Vector2i(floori(center.x / cell0), floori(center.y / cell0)), outer_radius_m, world_seed,
			bands.circumference_m, bands]
		if bands_key != _bands_key:
			_bands_key = bands_key
			bands.world_seed = world_seed
			bands.update(center, outer_radius_m)
	var cell := ring_half_m * 2.0 / float(GRID)
	var origin := Vector2i(floori(center.x / cell), floori(center.y / cell))
	# The voxel window is chunk-snapped around the player: the hole is exactly that rectangle, so the
	# ring rebuilds when the player's chunk changes as well as when the lattice cell does.
	var win_center := Vector2((floorf(center.x / CHUNK_METERS) + 0.5) * CHUNK_METERS,
		(floorf(center.y / CHUNK_METERS) + 0.5) * CHUNK_METERS)
	if lod_hole:
		win_center = hole.get_center()
	var rev := ChunkRecords.revision()
	var built := _req.built
	var same := built != null and built.same_target(origin, win_center, radius_chunks, world_seed, circumference_m, hole, ring_half_m) \
		and (_mesh_inst != null or _task >= 0)
	# Same target: only a newer set of recorded chunks can still ask for a rebuild, debounced.
	if same and (built.records_rev == rev or Time.get_ticks_msec() - _last_start_ms < record_debounce_ms):
		return false
	var r := Request.new()
	r.origin = origin
	r.window = win_center
	r.world_seed = world_seed
	r.radius = radius_chunks
	r.circ = circumference_m
	r.records_rev = rev
	r.hole = hole
	r.half = ring_half_m
	WorldShape.warm()   # the fabric snapshot is taken here, never first on a worker
	TerrainSliceScript.warm_polar_caches()   # and the polar caches `polar_ground` reads
	var snap: Dictionary = {}
	# The ring is centred on the lattice cell origin, up to a whole cell from the window centre.
	var wc := Vector2i(floori(win_center.x / CHUNK_METERS), floori(win_center.y / CHUNK_METERS))
	var reach := int(ceil((ring_half_m + cell) / CHUNK_METERS)) + 1
	var circ_chunks := TerrainSliceScript.circumference_chunks()
	var window_rev := ChunkRecords.window_revision(wc, reach, circ_chunks)
	if same and window_rev == built.window_rev:
		built.records_rev = rev   # the change lies outside the ring (per-region revision): nothing to redraw
		return false
	if not ChunkRecords.is_empty():
		snap = ChunkRecords.snapshot_near(wc, reach, circ_chunks)
	r.window_rev = window_rev
	r.args = {
		"seed": world_seed, "w": circumference_m,
		"ring_center": Vector2(float(origin.x) * cell, float(origin.y) * cell),
		"half_m": ring_half_m, "window_half_m": window_half_m, "window_center": win_center,
		"snap": snap,
	}
	_req.built = r
	rebuilds_requested += 1
	_req.discarded = null   # a newer request supersedes whatever `_exit_tree` set aside
	if _task >= 0:
		if _req.queued != null:
			rebuilds_dropped += 1   # the queued request never ran
		_req.queued = r
	else:
		_start(r)
	return true

func _start(r: Request) -> void:
	builds_started += 1
	_last_start_ms = Time.get_ticks_msec()
	_control = BuildControl.new()
	r.args["control"] = _control
	_req.running = r
	# #397 — the task is a STATIC function on the script, handed the request args (never mutated on the main thread once running): a task
	# bound to this node keeps the node locked while it runs, so freeing the ring mid-build failed
	# ("Object is locked and can't be freed") and leaked it.
	_task = WorkerThreadPool.add_task(Callable(get_script(), "_build_job").bind(r.args, _control))

static func _build_job(a: Dictionary, control: BuildControl) -> void:
	control.mesh = build_mesh(a["seed"], a["w"], a["ring_center"], a["half_m"], a["window_half_m"], a["window_center"], control, a["snap"])

## True while a lattice build is in flight or queued.
func is_building() -> bool:
	return _task >= 0

## Swap in a finished build (non-blocking). With `block` true, waits for every pending build.
## Returns true when a mesh was swapped in.
func poll(block: bool = false) -> bool:
	var swapped := false
	while _task >= 0:
		if not block and not WorkerThreadPool.is_task_completed(_task):
			break
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		var mesh: ArrayMesh = _control.mesh if _control != null else null
		if _control != null:
			_control.mesh = null
		if mesh == null:   # the build was aborted: nothing to apply
			if _req.queued != null:
				rebuilds_dropped += 1   # the queued request never ran
			_req.queued = null
			break
		if _req.queued == null:
			_drawn_req = _req.running
			_swap_in(mesh)
			rebuilds_completed += 1
			swapped = true
		else:   # superseded while building: drop this one, build the newest request
			rebuilds_dropped += 1
			var next := _req.queued
			_req.queued = null
			restarts += 1
			_start(next)
	return swapped

func _swap_in(mesh: ArrayMesh) -> void:
	if mesh == null:
		return
	if _mesh_inst != null:
		_mesh_inst.queue_free()
	if _standin != null:
		_standin.queue_free()
		_standin = null
	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.name = "DistantRing"
	_mesh_inst.mesh = mesh
	_mesh_inst.material_override = Horizon.curvature_material(circumference_m)
	_mesh_inst.layers = 1 | RING_RENDER_LAYER
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_inst.position = _origin.value
	add_child(_mesh_inst)

func _process(_delta: float) -> void:
	poll()

## Leaving the tree aborts the in-flight build (the worker stops at its next row) instead of
## waiting out a whole lattice, and drops any queued request and any result. The discarded request
## is remembered so a reparent (exit, then re-enter) rebuilds the ring.
func _exit_tree() -> void:
	_join_worker(true)

## Phase 120 — a worker started while detached is still joined if the node is freed: `_exit_tree`
## never ran for it.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_join_worker(false)

func _join_worker(remember: bool) -> void:
	if fills_pending():
		_harvest_fill_jobs(null, true)   # joined and dropped: the next `rebuild` reads the list again
		_fills_owed = true
	if _task < 0:
		return
	if _control != null:
		_control.aborted = true
	WorkerThreadPool.wait_for_task_completion(_task)
	if remember:
		_req.discarded = _req.queued if _req.queued != null else _req.running
	if _req.queued != null:
		rebuilds_dropped += 1   # the aborted running request is superseded (or the queued one never runs)
	_task = -1
	_req.queued = null

## Re-requests a build `_exit_tree` discarded. A fresh `BuildControl` (abort flag clear) is made by
## `_start`.
func _enter_tree() -> void:
	var r := _req.discarded
	if r == null:
		return
	_req.discarded = null
	if _task < 0:
		restarts += 1
		_start(r)
	elif _req.queued == null:   # a build is already running: the discarded request waits behind it
		_req.queued = r

## The ring's mesh: GRID × GRID cells centred on `ring_center` spanning ±`half_m`, with the voxel
## window (`window_half_m` around `window_center`) cut out EXACTLY: a cell wholly inside is skipped, a
## cell the window edge crosses is clipped to the part outside it, and a skirt wall drops below the
## ring along the window's edge so no gap shows between the ring and the voxel chunks' side.
##
## Heights are the shape's PLUS the detail noise the voxel ground adds (a land vertex sits `RING_DROP`
## below the voxel ground there), floored at the sea level so the ocean reads as a flat sheet. Clipped
## vertices are sampled where they lie rather than interpolated, so the ring meets the voxel ground at
## the window edge to within the sub-metre difference between the shape's chunk-cell interpolation and
## its direct evaluation. Farther out the lattice is coarse (a cell is 10 × the window's chunk
## width / 64 across) and the detail is sampled, not filtered: the ring is a backdrop, not ground.
## Only the LOCAL player's window is cut; a remote peer's window lies under the ring's sheet.
static func build_mesh(seed_v: int, w: float, ring_center: Vector2, half_m: float, win_half_m: float, window_center: Vector2, control: BuildControl = null, snap: Dictionary = {}) -> ArrayMesh:
	var cell := half_m * 2.0 / float(GRID)
	var sea := WorldShape.sea_level()
	var noise := FastNoiseLite.new()   # this build's own: FastNoiseLite is not shared across threads
	TerrainSliceScript.configure_noise(noise, seed_v)
	var painter := _painter(noise, seed_v, w, snap, sea)   # after configure_noise; one painter for the whole ring build (shared biome cache)
	var heights := PackedFloat32Array()
	heights.resize((GRID + 1) * (GRID + 1))
	for j in GRID + 1:
		if control != null:
			if control.aborted:
				return null
			control.rows += 1
		for i in GRID + 1:
			var x := ring_center.x - half_m + float(i) * cell
			var z := ring_center.y - half_m + float(j) * cell
			heights[j * (GRID + 1) + i] = ground_at(noise, seed_v, x, z, w, snap)
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var wl := window_center.x - win_half_m
	var wr := window_center.x + win_half_m
	var wb := window_center.y - win_half_m
	var wt := window_center.y + win_half_m
	for j in GRID:
		if control != null:
			if control.aborted:
				return null
			control.rows += 1
		for i in GRID:
			var x0 := ring_center.x - half_m + float(i) * cell
			var z0 := ring_center.y - half_m + float(j) * cell
			var x1 := x0 + cell
			var z1 := z0 + cell
			if x1 <= wl or x0 >= wr or z1 <= wb or z0 >= wt:   # clear of the window: the whole cell
				_add_quad(vertices, colors, normals, indices, sea, painter, x0, z0, x1, z1,
					heights[j * (GRID + 1) + i], heights[j * (GRID + 1) + i + 1],
					heights[(j + 1) * (GRID + 1) + i + 1], heights[(j + 1) * (GRID + 1) + i])
				continue
			if x0 >= wl and x1 <= wr and z0 >= wb and z1 <= wt:
				continue   # wholly inside the voxel window: the voxel chunks draw it
			# The window edge crosses this cell: the part outside it is up to four strips, each cut finely
			# along the window edge (see `_add_strip`) so the ring follows the voxel ground there.
			if x0 < wl:
				_add_strip(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, x0, z0, wl, z1, true, true)
			if x1 > wr:
				_add_strip(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, wr, z0, x1, z1, true, false)
			var mx0 := maxf(x0, wl)
			var mx1 := minf(x1, wr)
			if z0 < wb:
				_add_strip(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, mx0, z0, mx1, wb, false, true)
			if z1 > wt:
				_add_strip(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, mx0, wt, mx1, z1, false, false)
	_add_skirt(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, window_center, win_half_m)
	if not _add_polar(vertices, colors, normals, indices, noise, seed_v, w, snap, sea, painter, ring_center, half_m, heights, control):
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	if not vertices.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## The ground height the voxel ground has at (x, z) to within the shape's interpolation: the
## shape plus the detail noise, clamped to the fabric's height range.
static func ground_at(noise: FastNoiseLite, seed_v: int, x: float, z: float, w: float, snap: Dictionary = {}) -> float:
	var h := TerrainSliceScript.shape_height_in(snap, seed_v, x, z, w) + TerrainSliceScript.detail_of(noise, x, z)
	var ground := TerrainSliceScript.polar_ground(seed_v, clampf(h, WorldShape.min_height(), WorldShape.max_height()), x, z, w)
	# Phase 217: a lake or river is drawn as its flat surface (the ring is a backdrop, the bed is under the window).
	var fresh := Hydrology.surface_at(seed_v, x, z)
	return ground if is_nan(fresh) else fresh

## The y a ring vertex at ground height `h` is drawn at.
static func ring_y(h: float, sea: float) -> float:
	return maxf(h, sea) - RING_DROP

## A rectangle outside the window with its window-side edge on the window's edge. `along_z` says that
## edge runs along Z (else X); `near_high` that it is the rectangle's high side. The rectangle is cut
## every `EDGE_STEP` along that edge: window-side vertices are sampled exactly, far-side ones
## interpolate the exact far corners.
static func _add_strip(vertices: PackedVector3Array, colors: PackedColorArray, normals: PackedVector3Array,
		indices: PackedInt32Array, noise: FastNoiseLite, seed_v: int, w: float, snap: Dictionary, sea: float, painter: DistantPaint,
		x0: float, z0: float, x1: float, z1: float, along_z: bool, near_high: bool) -> void:
	var lo := z0 if along_z else x0
	var hi := z1 if along_z else x1
	var n := maxi(int(ceil((hi - lo) / EDGE_STEP)), 1)
	var near := (x1 if near_high else x0) if along_z else (z1 if near_high else z0)
	var far := (x0 if near_high else x1) if along_z else (z0 if near_high else z1)
	var far_lo := _ground_along(noise, seed_v, w, snap, lo, far, along_z)
	var far_hi := _ground_along(noise, seed_v, w, snap, hi, far, along_z)
	var prev_t := lo
	var prev_near := _ground_along(noise, seed_v, w, snap, lo, near, along_z)
	var prev_far := far_lo
	for k in range(1, n + 1):
		var t := lerpf(lo, hi, float(k) / float(n))
		var h_near := _ground_along(noise, seed_v, w, snap, t, near, along_z)
		var h_far := lerpf(far_lo, far_hi, float(k) / float(n))
		var a := minf(near, far)
		var b := maxf(near, far)
		var lo_h := prev_far if near_high else prev_near
		var hi_h := prev_near if near_high else prev_far
		var lo_h2 := h_far if near_high else h_near
		var hi_h2 := h_near if near_high else h_far
		if along_z:
			_add_quad(vertices, colors, normals, indices, sea, painter, a, prev_t, b, t, lo_h, hi_h, hi_h2, lo_h2)
		else:
			_add_quad(vertices, colors, normals, indices, sea, painter, prev_t, a, t, b, lo_h, lo_h2, hi_h2, hi_h)
		prev_t = t
		prev_near = h_near
		prev_far = h_far

## `ground_at` for a point given as (`along`, `across`): along the strip's cut direction and across
## it. `along_z` strips run along Z (x = across, z = along); the others along X.
static func _ground_along(noise: FastNoiseLite, seed_v: int, w: float, snap: Dictionary, along: float, across: float, along_z: bool) -> float:
	if along_z:
		return ground_at(noise, seed_v, across, along, w, snap)
	return ground_at(noise, seed_v, along, across, w, snap)

static func _add_quad(vertices: PackedVector3Array, colors: PackedColorArray, normals: PackedVector3Array,
		indices: PackedInt32Array, sea: float, painter: DistantPaint, x0: float, z0: float, x1: float, z1: float,
		h00: float, h10: float, h11: float, h01: float) -> void:
	var base := vertices.size()
	vertices.append(Vector3(x0, ring_y(h00, sea), z0))
	vertices.append(Vector3(x1, ring_y(h10, sea), z0))
	vertices.append(Vector3(x1, ring_y(h11, sea), z1))
	vertices.append(Vector3(x0, ring_y(h01, sea), z1))
	for v in [[h00, x0, z0], [h10, x1, z0], [h11, x1, z1], [h01, x0, z1]]:
		colors.append(painter.color(v[1], v[2], v[0]))
	var n := (vertices[base + 2] - vertices[base]).cross(vertices[base + 1] - vertices[base]).normalized()
	if n.y < 0.0:
		n = -n
	for _k in 4:
		normals.append(n)
	indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])

## The wall around the window's edge: a strip of quads per side, sampled every ~2 m, from the ring's
## height down `SKIRT_DEPTH`, so the ring never shows a sliver of sky between itself and the voxel
## chunks' outer wall.
static func _add_skirt(vertices: PackedVector3Array, colors: PackedColorArray, normals: PackedVector3Array,
		indices: PackedInt32Array, noise: FastNoiseLite, seed_v: int, w: float, snap: Dictionary, sea: float, painter: DistantPaint,
		window_center: Vector2, win_half_m: float) -> void:
	var steps := maxi(int(ceil(win_half_m)), 1)   # ~2 m per step along each 2 * window_half_m side
	var corners := [
		Vector2(window_center.x - win_half_m, window_center.y - win_half_m),
		Vector2(window_center.x + win_half_m, window_center.y - win_half_m),
		Vector2(window_center.x + win_half_m, window_center.y + win_half_m),
		Vector2(window_center.x - win_half_m, window_center.y + win_half_m),
	]
	for side in 4:
		var a: Vector2 = corners[side]
		var b: Vector2 = corners[(side + 1) % 4]
		var out_n := Vector3((b - a).y, 0.0, -(b - a).x).normalized()   # outward-facing for this winding
		var prev_top := Vector3.ZERO
		var prev_h := 0.0
		var prev_p := a
		for k in steps + 1:
			var p := a.lerp(b, float(k) / float(steps))
			var h := ground_at(noise, seed_v, p.x, p.y, w, snap)
			var top := Vector3(p.x, ring_y(h, sea), p.y)
			if k > 0:
				var base := vertices.size()
				vertices.append(prev_top)
				vertices.append(top)
				vertices.append(top - Vector3(0.0, SKIRT_DEPTH, 0.0))
				vertices.append(prev_top - Vector3(0.0, SKIRT_DEPTH, 0.0))
				var c0 := painter.color(prev_p.x, prev_p.y, prev_h)
				var c1 := painter.color(p.x, p.y, h)
				colors.append(c0)
				colors.append(c1)
				colors.append(c1)
				colors.append(c0)
				for _k in 4:
					normals.append(out_n)
				indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
			prev_top = top
			prev_h = h
			prev_p = p

## Phase 164 — the polar rings around the square lattice. Ring 0 is the square's boundary row (its
## 4 × GRID vertices, corners included, with the heights the square used, so the two share every edge
## vertex); ring k ≥ 1 lies on a circle of radius `first_polar_radius` × q^(k−1), the last one at
## `outer_radius_for`. Every ring has a vertex on each ray from `ring_center` through a boundary vertex,
## so a cell between two rays is a quad and the corners of the square are vertices, never cut across.
## Vertices are shared between cells (smooth normals): the polar part costs (POLAR_RINGS + 1) × 4 × GRID
## vertices. Returns false when the build was aborted.
static func _add_polar(vertices: PackedVector3Array, colors: PackedColorArray, normals: PackedVector3Array,
		indices: PackedInt32Array, noise: FastNoiseLite, seed_v: int, w: float, snap: Dictionary, sea: float, painter: DistantPaint,
		ring_center: Vector2, half_m: float, heights: PackedFloat32Array, control: BuildControl) -> bool:
	var cell := half_m * 2.0 / float(GRID)
	var n := 4 * GRID
	var dirs: Array[Vector2] = []
	var base := vertices.size()
	# Ring 0: the boundary row, counter-clockwise from the (-half, -half) corner.
	for s in n:
		var side := s / GRID
		var t := s % GRID
		var ij := Vector2i.ZERO
		match side:
			0: ij = Vector2i(t, 0)
			1: ij = Vector2i(GRID, t)
			2: ij = Vector2i(GRID - t, GRID)
			_: ij = Vector2i(0, GRID - t)
		var p := Vector2(ring_center.x - half_m + float(ij.x) * cell, ring_center.y - half_m + float(ij.y) * cell)
		var h := heights[ij.y * (GRID + 1) + ij.x]
		dirs.append((p - ring_center).normalized())
		vertices.append(Vector3(p.x, ring_y(h, sea), p.y))
		colors.append(painter.color(p.x, p.y, h))
	var r1 := first_polar_radius(half_m)
	var q := pow(outer_radius_for(half_m, w) / r1, 1.0 / float(POLAR_RINGS - 1))
	for k in range(1, POLAR_RINGS + 1):
		if control != null:
			if control.aborted:
				return false
			control.rows += 1
		var r := r1 * pow(q, float(k - 1)) if k < POLAR_RINGS else outer_radius_for(half_m, w)
		for s in n:
			var p := ring_center + dirs[s] * r
			var h := ground_at(noise, seed_v, p.x, p.y, w, snap)
			vertices.append(Vector3(p.x, ring_y(h, sea), p.y))
			colors.append(painter.color(p.x, p.y, h))
	var acc := PackedVector3Array()
	acc.resize(n * (POLAR_RINGS + 1))
	for k in POLAR_RINGS:
		for s in n:
			var a := base + k * n + s
			var b := base + k * n + (s + 1) % n
			var c := base + (k + 1) * n + (s + 1) % n
			var d := base + (k + 1) * n + s
			indices.append(a)
			indices.append(b)
			indices.append(c)
			indices.append(a)
			indices.append(c)
			indices.append(d)
			var f := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a])
			if f.y < 0.0:
				f = -f
			acc[a - base] += f
			acc[b - base] += f
			acc[c - base] += f
			acc[d - base] += f
	for v in acc:
		var nv := v.normalized() if v.length_squared() > 0.0 else Vector3.UP
		normals.append(nv)
	return true

## Number of collision bodies in this ring's subtree — always 0 (asserted by the suite).
func collision_body_count() -> int:
	return _count_collision(self)

static func _count_collision(n: Node) -> int:
	var c := 1 if n is CollisionObject3D or n is CollisionShape3D else 0
	for ch in n.get_children():
		c += _count_collision(ch)
	return c
