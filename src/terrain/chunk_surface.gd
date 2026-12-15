extends Node3D
const SurfaceProbe := preload("res://src/terrain/surface_probe.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
## Phase 239 — one chunk's ground surface, drawn through the RenderingServer instead of a
## `MeshInstance3D`. The mesh is a server resource (`mesh_add_surface_from_arrays`) and the instance
## is placed in the node's world and follows its transform, so a streamed chunk costs two server
## calls and one light node rather than a scene-tree `MeshInstance3D` with its notifications. The
## node frees both RIDs when it leaves the game (`NOTIFICATION_PREDELETE`).

var _mesh: RID = RID()
var _instance: RID = RID()
var _vertex_count := 0
## Phase 305: the built triangles, kept so a tree or a loose item can ask the drawn ground its height
## (`DrawnGround`). `serial` orders surfaces by when they were built, the newest being the one being faded in.
var _verts := PackedVector3Array()
var _indices := PackedInt32Array()
var _grid: Dictionary = {}
var serial := 0
static var _next_serial := 0
## Phase 319 (#787): bumped whenever a surface in the `drawn_ground` group appears, is indexed, moves or leaves, so
## `DrawnGround`'s cell index knows when it is stale.
static var generation := 0
## The extent and the triangle grid are built on a worker thread when the game runs (the suite builds them on
## first use instead, so its reads need no frames): reading them for every surface on the main thread cost ~100 ms a frame.
var _rect := Rect2()
var _indexed := false
var _index_task := -1
var _setups := 0   # counts `setup` calls: a deferred index notice from an orphaned job of an earlier setup is dropped
var _job: IndexJob = null
## Index tasks of surfaces freed before their task finished: never waited on at free (a world regen frees hundreds
## of surfaces whose tasks sit queued behind chunk builds, and blocking on each stalled the client past its ENet
## timeout). The job holds its own copy of the arrays, so the task outlives the node; it is reaped once complete.
static var _orphans: Array = []   # of { task: int, job: IndexJob }: a Callable holds no reference, so the entry keeps the job alive

## The extent and the triangle grid of one surface, built off the main thread from its own references to the arrays.
class IndexJob extends RefCounted:
	var verts: PackedVector3Array
	var indices: PackedInt32Array
	var rect := Rect2()
	var grid: Dictionary = {}
	var done := false
	var owner_id := 0
	var setup_no := 0
	func _init(v: PackedVector3Array, i: PackedInt32Array, id: int, no: int = 0) -> void:
		verts = v
		indices = i
		owner_id = id
		setup_no = no
	func run() -> void:
		rect = rect_of(verts)
		grid = SurfaceProbe.build_grid(verts, indices)
		done = true
		IndexJob.notify.call_deferred(owner_id, setup_no)
	## Main thread (deferred from the worker): the surface, if still alive, is now indexed. Static on the job
	## class so the worker closure never references the (possibly freed) node.
	static func notify(id: int, no: int) -> void:
		var n := instance_from_id(id) as Node
		if n != null and n.is_inside_tree() and int(n.get("_setups")) == no:
			GameBus.ground_drawn.emit(n)
	static func rect_of(v: PackedVector3Array) -> Rect2:
		if v.is_empty():
			return Rect2()
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in v:
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.z))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.z))
		return Rect2(lo, hi - lo)

## Build the surface from a build's arrays and `material`. Returns false (and holds nothing) for empty arrays.
## `probe` false (an LOD ring's chunk) keeps the surface out of the `drawn_ground` group: nothing that reads the drawn
## ground (trees, loose items) stands past the voxel window, and indexing every ring chunk on the worker pool slowed
## the near chunks' builds (the flight step's coverage fell from ~100% to ~30% with Phase 305).
func setup(arrays: Dictionary, material: Material, probe: bool = true) -> bool:
	var verts: PackedVector3Array = arrays.get("vertices", PackedVector3Array())
	if verts.is_empty():
		return false
	if _instance.is_valid():   # a second setup replaces the first one's mesh
		RenderingServer.free_rid(_instance)
	if _mesh.is_valid():
		RenderingServer.free_rid(_mesh)
	_orphan_job()   # a second setup on a surface whose job still runs must not drop its task id
	_setups += 1
	if _indexed or not _verts.is_empty():   # a second setup: forget the first mesh's index
		_indexed = false
		_rect = Rect2()
		_grid = {}
		_verts = PackedVector3Array()
		_indices = PackedInt32Array()
		if has_meta("ground_rect"):   # DrawnGround.RECT_META (not preloaded here: it preloads this script)
			remove_meta("ground_rect")
		if not probe:
			remove_from_group("drawn_ground")
		generation += 1
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = verts
	surface[Mesh.ARRAY_NORMAL] = arrays["normals"]
	surface[Mesh.ARRAY_COLOR] = arrays["colors"]
	surface[Mesh.ARRAY_INDEX] = arrays["indices"]
	var flags := TerrainWeights.fill_surface(surface, arrays)   # Phase 242: the material weights, when built
	_mesh = RenderingServer.mesh_create()
	RenderingServer.mesh_add_surface_from_arrays(_mesh, RenderingServer.PRIMITIVE_TRIANGLES, surface, [], {}, flags)
	if material != null:
		RenderingServer.mesh_surface_set_material(_mesh, 0, material.get_rid())
	_instance = RenderingServer.instance_create()
	RenderingServer.instance_set_base(_instance, _mesh)
	_vertex_count = verts.size()
	if not probe:
		set_notify_transform(true)
		if is_inside_tree():
			_enter()
		return true
	_verts = verts
	_indices = arrays["indices"]
	_next_serial += 1
	serial = _next_serial
	add_to_group("drawn_ground")
	generation += 1
	if not OS.get_cmdline_user_args().has("--run-tests"):
		_reap_orphans()
		_job = IndexJob.new(_verts, _indices, get_instance_id(), _setups)
		_index_task = WorkerThreadPool.add_task(_job.run)
	set_notify_transform(true)
	if is_inside_tree():
		_enter()
	return true

## Phase 243 — the dithered level-change fade (the terrain shader's `lod_fade` instance uniform):
## 0..1 fading in, 2..3 fading out, 1 drawn whole. Only the high terrain shader declares it, so the
## caller sets it only on that path (`LodFade.enabled`).
func set_fade(f: float) -> void:
	if _instance.is_valid():
		RenderingServer.instance_geometry_set_shader_parameter(_instance, "lod_fade", f)

## Phase 243 — the render layers the surface is drawn on (an LOD ring's join the distant ring's layer).
func set_layers(mask: int) -> void:
	if _instance.is_valid():
		RenderingServer.instance_set_layer_mask(_instance, mask)

## Phase 305 — the drawn surface under `local_xz` (the node's own space): `{ y, normal }` or `{}`.
## Empty while the worker index is pending (never blocks the main thread on it); `ground_drawn` announces the finish.
func ground_at(local_xz: Vector2) -> Dictionary:
	if _verts.is_empty() or index_pending():
		return {}
	_ensure_index()
	return SurfaceProbe.sample_grid(_verts, _indices, _grid, local_xz)

## The xz extent of the built triangles in the node's space: `Rect2`. Precondition: `index_pending()` is false (this
## blocks on the worker job otherwise); `DrawnGround` always checks first.
func local_rect() -> Rect2:
	_ensure_index()
	return _rect

## True while the worker thread has not finished the extent and the grid: callers on the main thread skip the
## surface (the generator's height stands in) and are told again through `ground_drawn` once it is indexed.
func index_pending() -> bool:
	if _indexed or _job == null:
		return false
	if not _job.done:
		return true
	_adopt()
	return false

## Take the finished job's extent and grid (the task is complete: waiting on it only releases it).
func _adopt() -> void:
	WorkerThreadPool.wait_for_task_completion(_index_task)
	generation += 1
	_rect = _job.rect
	_grid = _job.grid
	_job = null
	_index_task = -1
	_indexed = true

## Hand a running index job to `_orphans` (its task is released once complete) and forget it.
func _orphan_job() -> void:
	if _job == null:
		return
	_reap_orphans()
	_orphans.append({ "task": _index_task, "job": _job })   # not waited on here, and the job must outlive its running task: see `_orphans`
	_job = null
	_index_task = -1

## Release the tasks of surfaces freed before their index finished, once each has finished.
static func _reap_orphans() -> void:
	var i := _orphans.size() - 1
	while i >= 0:
		if WorkerThreadPool.is_task_completed(int(_orphans[i]["task"])):
			WorkerThreadPool.wait_for_task_completion(int(_orphans[i]["task"]))
			_orphans.remove_at(i)
		i -= 1

## Finish the index (waiting for the worker, or building it here when no worker was started).
func _ensure_index() -> void:
	if _indexed:
		return
	if _job != null:
		_adopt()
		return
	generation += 1
	_rect = IndexJob.rect_of(_verts)
	_grid = SurfaceProbe.build_grid(_verts, _indices)
	_indexed = true

func has_surface() -> bool:
	return _instance.is_valid()

func vertex_count() -> int:
	return _vertex_count

func _enter() -> void:
	if _instance.is_valid():
		RenderingServer.instance_set_scenario(_instance, get_world_3d().scenario)
		RenderingServer.instance_set_transform(_instance, global_transform)
		RenderingServer.instance_set_visible(_instance, is_visible_in_tree())

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_TREE:
			generation += 1
			_enter()
		NOTIFICATION_EXIT_TREE:
			generation += 1
			if _instance.is_valid():
				RenderingServer.instance_set_scenario(_instance, RID())
		NOTIFICATION_TRANSFORM_CHANGED:
			if _verts.size() > 0:
				generation += 1
			if _instance.is_valid() and is_inside_tree():
				RenderingServer.instance_set_transform(_instance, global_transform)
		NOTIFICATION_VISIBILITY_CHANGED:
			if _instance.is_valid() and is_inside_tree():
				RenderingServer.instance_set_visible(_instance, is_visible_in_tree())
		NOTIFICATION_PREDELETE:
			_orphan_job()
			if _instance.is_valid():
				RenderingServer.free_rid(_instance)
			if _mesh.is_valid():
				RenderingServer.free_rid(_mesh)
			# Phase 243: a node freed while in the tree gets EXIT_TREE after this; it must not touch freed RIDs.
			_instance = RID()
			_mesh = RID()
