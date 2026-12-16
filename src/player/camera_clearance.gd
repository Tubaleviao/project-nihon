extends RefCounted
## Phase 304 — keeps the third-person camera out of solid ground. Pure functions: the physics sphere cast and the
## voxel field are read by `PlayerSlice`, and the suite drives the same functions with a voxel slice and no physics.
##
## The camera's near plane is a small rectangle, so a point test is not enough: `corner_offsets` gives the points
## around the camera (in its right/up basis) that must be clear too. A camera position is clear when none of them
## lies inside a solid run of the voxel column under it.

const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

## Radius of the sphere cast and of the ring of probe points: wider than the near plane's half diagonal
## (near 0.05 m, 60° fov, 16:9 → about 0.04 m) with a margin.
const RADIUS := 0.3
## Step of the walk along the arm that looks for the first solid point.
const STEP := 0.2
## Shortest arm: first-person distance, never on the pivot itself.
const MIN_ARM := 0.1
## How fast the arm eases back out (1/s); it moves in at once.
const EASE_OUT := 6.0
## The terrain's collision layer (`VoxelSlice.TERRAIN_COLLISION_LAYER`).
const TERRAIN_LAYER := 2

## Whether the point `p` (logical world position) is inside a solid run of its voxel column.
## `runs_at` maps a `Vector2` (x, z) to the column's runs (`{bottom, top}`), as `VoxelSlice.get_column_runs_at`.
static func point_solid(runs_at: Callable, p: Vector3) -> bool:
	for run in runs_at.call(Vector2(p.x, p.z)):
		if p.y >= float(run["bottom"]) and p.y <= float(run["top"]):
			return true
	return false

## The probe points around a camera at `p` with the given right and up axes: the centre and six points at RADIUS.
static func probe_points(p: Vector3, right: Vector3, up: Vector3) -> Array:
	var back := right.cross(up)
	return [p, p + right * RADIUS, p - right * RADIUS, p + up * RADIUS, p - up * RADIUS, p + back * RADIUS, p - back * RADIUS]

## Whether a camera at `p` is clear: none of its probe points is inside solid ground.
static func clear_at(runs_at: Callable, p: Vector3, right: Vector3, up: Vector3) -> bool:
	for q in probe_points(p, right, up):
		if point_solid(runs_at, q):
			return false
	return true

## The longest arm length in [MIN_ARM, `distance`] that keeps the camera clear, walking out from `pivot` along the
## unit vector `back` and stopping before the first blocked sample. A blocked pivot gives MIN_ARM.
static func arm_length(runs_at: Callable, pivot: Vector3, back: Vector3, right: Vector3, up: Vector3, distance: float) -> float:
	var good := 0.0
	var d := STEP
	while d < distance + STEP:
		var at := minf(d, distance)
		if not clear_at(runs_at, pivot + back * at, right, up):
			return maxf(good, MIN_ARM)
		good = at
		if at >= distance:
			break
		d += STEP
	return maxf(good, MIN_ARM)

## One frame of the arm: moves in at once, eases back out over `delta` seconds. `current` NAN snaps.
static func smooth(current: float, target: float, delta: float) -> float:
	if is_nan(current) or target <= current:
		return target
	return minf(lerpf(current, target, 1.0 - exp(-EASE_OUT * delta)), target)

## The arm length for `arm` (a Node3D whose +Z is the way back) at zoom `distance`: the sphere cast on the terrain
## collision layer, then the voxel field of `voxel_slice` (when given) as a fallback that needs no collider.
## `shift` is the scene origin offset (scene position = logical position + shift); `ground_clearance` backs the
## cast's hit off the surface.
## `kept` (the caller's own dictionary, empty at first) keeps the result while the arm holds still: see `KEEP_MS`.
static func target_length(arm: Node3D, distance: float, voxel_slice: Object, shift: Vector3, ground_clearance: float,
		kept: Variant = null) -> float:
	var from := arm.global_position
	var basis := arm.global_transform.basis
	if not (kept is Dictionary):
		return minf(cast_length(arm, from, basis, distance, ground_clearance, {}), voxel_length(voxel_slice, from, basis, distance, shift))
	var k: Dictionary = kept
	var key := [(from - shift).snapped(Vector3.ONE * 0.02), basis.z.snapped(Vector3.ONE * 0.002), distance, ground_clearance, voxel_slice]
	var now := Time.get_ticks_msec()
	if key != k.get("key", []) or now - int(k.get("at", -KEEP_MS - 1)) > KEEP_MS:
		k["key"] = key
		k["at"] = now
		k["len"] = minf(cast_length(arm, from, basis, distance, ground_clearance, k), voxel_length(voxel_slice, from, basis, distance, shift, k))
	return float(k["len"])

## How long a kept arm length stands for a still arm (a player crafting or fighting in place): an edit or a chunk's
## collision arriving beside the camera shows within this. Both reads are kept: the voxel walk is up to ~25 samples
## of seven points, and the sphere cast a physics query.
const KEEP_MS := 250

## The sphere cast's arm length (`distance` when nothing is hit). The shape and the query are made once and kept in
## `reuse` (the caller's dictionary): a new `SphereShape3D` each frame was a physics shape made and freed per frame.
static func cast_length(arm: Node3D, from: Vector3, basis: Basis, distance: float, ground_clearance: float, reuse: Dictionary) -> float:
	var params: PhysicsShapeQueryParameters3D = reuse.get("params")
	if params == null:
		var shape := SphereShape3D.new()
		shape.radius = RADIUS
		params = PhysicsShapeQueryParameters3D.new()
		params.shape = shape
		params.collision_mask = TERRAIN_LAYER
		reuse["params"] = params
	params.transform = Transform3D(Basis.IDENTITY, from)
	params.motion = basis.z.normalized() * distance
	var fractions := arm.get_world_3d().direct_space_state.cast_motion(params)
	if fractions.size() == 2 and fractions[0] < 1.0:
		return arm_from_fraction(fractions[0], distance, ground_clearance)
	return distance

## The arm length for a sphere cast's safe `fraction` of `distance`. The sphere centre at the safe fraction already
## stands RADIUS off the surface, so the fraction is used as it is (no RADIUS added back, which put an overlapping
## start, fraction 0, a RADIUS inside the ground): only the clearance beyond RADIUS is backed off. (#786)
static func arm_from_fraction(fraction: float, distance: float, ground_clearance: float) -> float:
	return minf(distance, maxf(fraction * distance - maxf(ground_clearance - RADIUS, 0.0), MIN_ARM))

## The voxel-field arm length for an arm at scene position `from` with `basis` (+Z the way back), or `distance` when
## there is no voxel slice. `shift` is the scene origin offset: the walk runs in logical positions (`from - shift`),
## which is what `get_column_runs_at` takes, so the columns are not shifted a second time.
## Phase 319 (#787): `reuse` (the caller's dictionary) keeps each tile's runs across frames while the camera stays among the
## same tiles, for `KEEP_MS` (an edit or a chunk arriving shows within that), so a camera moving inside one tile does not
## resolve its column again every frame.
static func voxel_length(voxel_slice: Object, from: Vector3, basis: Basis, distance: float, shift: Vector3, reuse: Variant = null) -> float:
	if voxel_slice == null or not voxel_slice.has_method("get_column_runs_at"):
		return distance
	# The walk's probe points land in the same few tiles; resolve each tile's runs once.
	var cache := {}
	if reuse is Dictionary:
		var now := Time.get_ticks_msec()
		var held: Dictionary = reuse.get("tile_runs", {})
		# #841: also dropped when a surface was drawn or changed (`ChunkSurface.generation`), so an edit is not read stale.
		if now - int(reuse.get("tile_runs_at", now)) > KEEP_MS or reuse.get("tile_runs_slice") != voxel_slice \
				or reuse.get("tile_runs_gen") != ChunkSurface.generation:
			held = {}
			reuse["tile_runs_at"] = now
			reuse["tile_runs_slice"] = voxel_slice
			reuse["tile_runs_gen"] = ChunkSurface.generation
		reuse["tile_runs"] = held
		cache = held
	var runs_at := func(xz: Vector2) -> Array:
		var key := Vector2i(floori(xz.x / VoxelConsts.TILE_SIZE), floori(xz.y / VoxelConsts.TILE_SIZE))
		if not cache.has(key):
			cache[key] = voxel_slice.get_column_runs_at(xz)
		return cache[key]
	return arm_length(runs_at, from - shift, basis.z.normalized(), basis.x.normalized(), basis.y.normalized(), distance)
