extends Node
## Phase 247 — ground cover: grass tufts and bushes drawn on the natural ground round the camera. Client-only: never
## synced, never saved, absent on a dedicated server or a headless boot (`attach` makes nothing there).
##
## A chunk that attaches announces its built arrays on `GameBus.chunk_surface_built`. Once the chunk is within the
## fade distance a worker runs `GroundCoverEmit.emit` on those arrays (the plants of every tile from (seed, tile) and
## the drawn surface), and the main thread only uploads the transforms: one MultiMesh per (mesh group, 16 m quadrant)
## under the chunk's root, so a chunk that streams out takes its cover along. The instances of a cell are ordered by
## density level, so the density that falls with distance is one `visible_instance_count` per cell, set a few times
## a second; nothing walks tiles or instances on the main thread. A rebuilt chunk (a placed block, a mined tile, any
## edit) announces again, its cover is emitted anew from the new mesh and swapped in when ready: a tile with a placed
## block or a dug surface grows nothing in it. The fade distance is the `nihon/graphics/ground_cover_distance`
## setting (the options window; 0 turns the cover off).

const Emit := preload("res://src/terrain/ground_cover_emit.gd")
const Rules := preload("res://src/terrain/ground_cover_rules.gd")
const Meshes := preload("res://src/terrain/ground_cover_meshes.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")

const FADE_SETTING := "nihon/graphics/ground_cover_distance"
const DEFAULT_FADE := 48.0
const MAX_FADE := 128.0
const ASK_METRES := MAX_FADE + 48.0      ## a chunk without arrays this near asks for a rebuild when the cover is wanted
const KEEP_METRES := ASK_METRES + 16.0   ## arrays are held up to here (above ASK_METRES, so an asked rebuild keeps them)
const TICK_SECONDS := 0.2
const MAX_IN_FLIGHT := 2
## Placeholder tints by kind (production art replaces the meshes and may recolour them).
const TINTS := {
	"GrassTuft": Color(0.42, 0.68, 0.24), "TallGrass": Color(0.6, 0.72, 0.3), "Bush": Color(0.22, 0.46, 0.2),
	"MossTuft": Color(0.28, 0.55, 0.45), "GlowBush": Color(0.35, 0.8, 0.75),
}

var voxel: Node               ## the VoxelSlice (world seed, biome of a chunk)
var chunks: Node              ## the ChunkManager (its streaming state gates the work)
var viewer_override: Variant = null   ## a Vector3 a test stands the camera at
var applied: int = 0          ## chunks whose cover was uploaded (a diagnostic; the suite reads it)

var _state: Dictionary = {}   ## chunk (Vector2i) -> { root, arrays, container, cells, token, cap_done, stale, building, shown }
var _tasks: Array = []
var _meshes: Array = []
var _material: ShaderMaterial
var _layer_names: Array = []
var _timer := 0.0
var _next_token := 0          ## unique per announcement and per emit, never reused (a recreated state cannot match an old task)
var _last_viewer: Variant = null
var _sway_on := true

## The cover node for a rendered client, or null (nothing is made on a headless boot).
static func attach(root: Node, voxel_slice: Node, chunk_manager: Node) -> Node:
	if DisplayServer.get_name() == "headless" or voxel_slice == null:
		return null
	var gc: Node = (load("res://src/terrain/ground_cover.gd") as GDScript).new()
	gc.name = "GroundCover"
	gc.voxel = voxel_slice
	gc.chunks = chunk_manager
	root.add_child(gc)
	return gc

static func fade_metres() -> float:
	return clampf(float(ProjectSettings.get_setting(FADE_SETTING, DEFAULT_FADE)), 0.0, MAX_FADE)

func _ready() -> void:
	GameBus.chunk_surface_built.connect(on_surface_built)
	GameBus.chunk_unloaded.connect(on_chunk_unloaded)

func _exit_tree() -> void:
	if GameBus.chunk_surface_built.is_connected(on_surface_built):
		GameBus.chunk_surface_built.disconnect(on_surface_built)
	if GameBus.chunk_unloaded.is_connected(on_chunk_unloaded):
		GameBus.chunk_unloaded.disconnect(on_chunk_unloaded)
	for t: Dictionary in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(t["id"]))
	_tasks.clear()

func _process(delta: float) -> void:
	_poll(false)
	_timer += delta
	if _timer < TICK_SECONDS:
		return
	_timer = 0.0
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if viewer_override != null:
		tick(viewer_override)
	elif cam != null:
		tick(cam.global_position)

## A chunk's drawn surface was (re)built: remember its arrays and mark its cover stale; it is emitted when the chunk is
## within reach. The cover already drawn keeps showing until the new one is ready.
func on_surface_built(chunk: Vector2i, arrays: Dictionary, root: Node3D) -> void:
	if arrays.get("custom0", PackedByteArray()).is_empty() or arrays.get("vertices", PackedVector3Array()).is_empty():
		return
	var st: Dictionary = _state.get(chunk, {})
	if st.is_empty():
		st = { "cells": [], "container": null, "token": 0, "cap_done": 0.0, "task": -1, "shown": false, "asked": false }
		_state[chunk] = st
	_next_token += 1
	st["root"] = root
	st["arrays"] = _slim(arrays) if _keeps_arrays(st) else {}
	st["token"] = _next_token
	st["stale"] = true
	st["asked"] = false
	var box: Variant = st["container"]
	if box != null and is_instance_valid(box) and (box as Node).get_parent() != root:
		(box as Node).get_parent().remove_child(box)   # the old root is on its way out: the cover moves to the new one
		root.add_child(box)

## The keys the emit reads: holding the whole build dictionary would pin every array of the chunk.
static func _slim(a: Dictionary) -> Dictionary:
	var out := {}
	for k in ["vertices", "normals", "indices", "custom0", "custom1", "smooth_vertex_count", "local", "lod", "fresh_water"]:
		if a.has(k):
			out[k] = a[k]
	return out

## Arrays are kept only for chunks the fade distance can reach and never while the option is off; a chunk dropped here
## asks for a rebuild when the cover is wanted (`tick`). The distance is the one `tick` uses (the chunk root against the
## viewer, both in the rebased scene frame): measuring from the chunk index instead put every chunk far from the
## world origin out of reach, so `tick` asked for a rebuild that dropped the arrays again, without end.
func _keeps_arrays(st: Dictionary) -> bool:
	if fade_metres() <= 0.0:
		return false
	if _last_viewer == null:
		return true
	return _chunk_distance(st, _last_viewer) <= KEEP_METRES

func on_chunk_unloaded(chunk: Vector2i) -> void:
	var st: Dictionary = _state.get(chunk, {})
	if st.is_empty():
		return
	_drop_container(st)
	_state.erase(chunk)

## Work out what each tracked chunk needs for a camera at `viewer` (world metres): start an emit for a chunk whose
## cover is missing, stale or too thin for how near it now is, and set every cell's visible count.
func tick(viewer: Vector3) -> void:
	var fade := fade_metres()
	_last_viewer = viewer
	_sync_sway()
	var wanted: Array = []
	for chunk: Vector2i in _state.keys():
		var st: Dictionary = _state[chunk]
		if not is_instance_valid(st["root"]):
			_drop_container(st)
			_state.erase(chunk)
			continue
		if fade <= 0.0:
			if not (st["cells"] as Array).is_empty():
				_drop_container(st)
			continue
		var d := _chunk_distance(st, viewer)
		var need := _quantise(Rules.density_factor(d, fade))
		if (st["arrays"] as Dictionary).is_empty():
			if d > ASK_METRES:
				continue
			if need > 0.0 and bool(st["stale"]) and not bool(st["asked"]) and chunks != null and is_instance_valid(chunks):
				st["asked"] = true   # the arrays were let go (the option was off, or the chunk was far): rebuild announces them again
				chunks.request_rebuild(chunk)
			_update_cells(st, viewer, fade, d)
			continue
		if d > KEEP_METRES:
			st["arrays"] = {}
		elif need > 0.0 and int(st["task"]) < 0 and int(st["failed"] if st.has("failed") else -1) != int(st["token"]) and (need > float(st["cap_done"]) or bool(st["stale"])):
			wanted.append([d, chunk, need])
		_update_cells(st, viewer, fade, d)
	if wanted.is_empty() or _tasks.size() >= MAX_IN_FLIGHT or _holding_back():
		return
	wanted.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	for w: Array in wanted:
		if _tasks.size() >= MAX_IN_FLIGHT:
			break
		_start(w[1], float(w[2]))

## No cover work while the first ring is not up, the window is catching up or the body is moving fast.
func _holding_back() -> bool:
	if chunks == null or not is_instance_valid(chunks):
		return false
	return not bool(chunks.is_first_ring_ready()) or bool(chunks.is_catching_up()) or bool(chunks.is_moving_fast())

## The density share quantised up to the level steps (one emit serves a range of distances).
static func _quantise(f: float) -> float:
	return ceilf(f * float(Emit.LEVELS)) / float(Emit.LEVELS) if f > 0.0 else 0.0

func _root_position(root: Node3D) -> Vector3:
	return root.global_position if root.is_inside_tree() else root.position

## Horizontal metres from `viewer` to the nearest point of the chunk's square.
func _chunk_distance(st: Dictionary, viewer: Vector3) -> float:
	var root: Node3D = st["root"]
	var c: Vector3 = _root_position(root) + (root.get_meta("centre", Vector3(16, 0, 16)) as Vector3)
	var half := float(Emit.CHUNK_TILES) * Emit.TILE * 0.5
	var dx := maxf(absf(viewer.x - c.x) - half, 0.0)
	var dz := maxf(absf(viewer.z - c.z) - half, 0.0)
	return sqrt(dx * dx + dz * dz)

func _update_cells(st: Dictionary, viewer: Vector3, fade: float, chunk_dist: float) -> void:
	var cells: Array = st["cells"]
	if cells.is_empty():
		return
	if chunk_dist >= fade:
		if bool(st["shown"]):
			st["shown"] = false
			for c: Dictionary in cells:
				(c["node"] as Node3D).visible = false
		return
	st["shown"] = true
	var base := _root_position(st["root"])
	for c: Dictionary in cells:
		var mid: Vector3 = base + (c["aabb"] as AABB).get_center()
		var f := Rules.density_factor(viewer.distance_to(mid) - 11.0, fade)   # the nearest part of a 16 m cell is about 11 m from its middle
		var n := Emit.visible_count(c["ends"], f)
		var node := c["node"] as MultiMeshInstance3D
		node.visible = n > 0
		if n != int(c["shown_count"]):
			c["shown_count"] = n
			node.multimesh.visible_instance_count = n

func _start(chunk: Vector2i, cap: float) -> void:
	var st: Dictionary = _state[chunk]
	var a: Dictionary = st["arrays"]
	_ensure_assets()
	var job := {
		"vertices": a["vertices"], "normals": a["normals"], "indices": a["indices"],
		"custom0": a["custom0"], "custom1": a.get("custom1", PackedByteArray()),
		"fresh": a.get("fresh_water", null), "natural": mini(int(a.get("smooth_vertex_count", (a["vertices"] as PackedVector3Array).size())), (a["vertices"] as PackedVector3Array).size()),
		"local": bool(a.get("local", false)), "chunk": chunk, "biome": _biome(chunk), "seed": int(voxel._world_seed()),
		"full": int(a.get("lod", 1)) == 1, "table": Rules.kinds().duplicate(true), "layers": _layer_names,
		"sea": WorldShape.sea_level(), "cap": cap, "tints": TINTS,
	}
	var result: Array = [null]
	var id := WorkerThreadPool.add_task(func() -> void: result[0] = Emit.emit(job), false, "ground cover")
	_tasks.append({ "id": id, "chunk": chunk, "token": st["token"], "cap": cap, "result": result })
	st["task"] = id

func _biome(chunk: Vector2i) -> String:
	return str(voxel._biome_at(voxel._chunk_center_xz(chunk)))

func _sync_sway() -> void:
	if _material != null and Meshes.sway_enabled() != _sway_on:
		_sway_on = Meshes.sway_enabled()
		Meshes.apply_sway(_material)

func _ensure_assets() -> void:
	if not _meshes.is_empty():
		return
	_meshes = [Meshes.tuft(), Meshes.bush()]
	_material = Meshes.material()
	_sway_on = Meshes.sway_enabled()
	_layer_names.resize(TerrainWeights.LAYERS)
	_layer_names.fill("")
	for l: Dictionary in TerrainWeights.table()["layers"]:
		if int(l["layer"]) >= 0 and int(l["layer"]) < TerrainWeights.LAYERS:
			_layer_names[int(l["layer"])] = str(l["name"])

## Upload the finished emits (one a frame, or all with `wait`); returns how many were applied.
func _poll(wait: bool) -> int:
	var done := 0
	var i := 0
	while i < _tasks.size():
		var t: Dictionary = _tasks[i]
		if not wait and not WorkerThreadPool.is_task_completed(int(t["id"])):
			i += 1
			continue
		WorkerThreadPool.wait_for_task_completion(int(t["id"]))
		_tasks.remove_at(i)
		_apply(t)
		done += 1
		if not wait:
			break
	return done

## Finish every emit in flight and upload it (the suite's way to run the pipeline without frames).
func flush() -> int:
	return _poll(true)

func _apply(t: Dictionary) -> void:
	var st: Dictionary = _state.get(t["chunk"], {})
	if st.is_empty():
		return
	if int(st["task"]) == int(t["id"]):
		st["task"] = -1
	if int(t["token"]) != int(st["token"]) or not is_instance_valid(st["root"]):
		return   # the chunk was rebuilt (or went) while it ran: the next tick emits from the new mesh
	var out: Variant = (t["result"] as Array)[0]
	if not (out is Dictionary):
		st["failed"] = int(t["token"])   # the worker produced nothing: no retry until the mesh changes
		return
	var result: Dictionary = out
	var box := Node3D.new()
	box.name = "GroundCover"
	var cells: Array = []
	var fade := fade_metres()
	for c: Dictionary in result["cells"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _meshes[int(c["group"])]
		mm.instance_count = int(c["count"])
		mm.buffer = c["buffer"]
		mm.custom_aabb = c["aabb"]
		mm.visible_instance_count = 0
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = _material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visible = false
		box.add_child(node)
		cells.append({ "node": node, "ends": c["ends"], "aabb": c["aabb"], "shown_count": 0 })
	(st["root"] as Node3D).add_child(box)
	_drop_container(st)
	st["container"] = box
	st["cells"] = cells
	st["cap_done"] = float(t["cap"])
	st["stale"] = false
	st["shown"] = true
	applied += 1
	if fade > 0.0 and is_inside_tree() and viewer_override == null and get_viewport().get_camera_3d() != null:
		_update_cells(st, get_viewport().get_camera_3d().global_position, fade, 0.0)

func _drop_container(st: Dictionary) -> void:
	var box: Variant = st["container"]
	if box != null and is_instance_valid(box):
		var parent := (box as Node).get_parent()
		if parent != null:
			parent.remove_child(box)
		(box as Node).free()
	st["container"] = null
	st["cells"] = []
	st["cap_done"] = 0.0
	st["shown"] = false

## Cells and instances drawn at the moment (a diagnostic, and what the suite counts).
func visible_instances() -> int:
	var n := 0
	for st: Dictionary in _state.values():
		for c: Dictionary in st["cells"]:
			if (c["node"] as Node3D).visible:
				n += int(c["shown_count"])
	return n

func tracked_chunks() -> int:
	return _state.size()
