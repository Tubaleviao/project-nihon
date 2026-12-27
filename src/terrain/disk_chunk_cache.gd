extends RefCounted
## Phase 244 — chunk data kept on disk between visits and between sessions.
##
## Two layers, each one file per 32×32 chunk region (`RegionLayerFile`): `gen` holds the generator's
## output for a chunk (the host's; a later build reads it instead of generating) and `mesh` the arrays a
## build produced (the client's; a revisit decodes them on a worker instead of meshing). Every entry
## carries a 64-bit key made from `WORLDGEN_VERSION`, the worldgen fingerprint, the mesher version and what
## the build read (see `ChunkManager.disk_signature`): another key is a miss, never an error, and deleting
## the directory only costs time. The mesh layer is capped in bytes; past the cap the least recently used
## entries go first.
##
## Pure data and files, no nodes. Reads and writes are safe from worker threads.

const RegionLayerFile := preload("res://src/persistence/region_layer_file.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")
const TerrainSliceScript := preload("res://src/terrain/terrain_slice.gd")

## Bump when the mesh builders' output changes shape (a stale mesh is a miss).
## Phase 319 (#759) — the mesher is keyed by a digest of the files that decide a built mesh, not by a hand-bumped number a
## change can forget: any edit to one of these scripts, or to a terrain material (`TERRAIN_MATERIAL_DIR`), gives every
## chunk a new key and the old entries age out. A file that cannot be read stands in as its path, so a build without
## the sources still keys by something stable.
const MESHER_SOURCES := [
	"res://src/terrain/voxel_build.gd", "res://src/terrain/voxel_mesh.gd", "res://src/terrain/voxel_smooth.gd",
	"res://src/terrain/voxel_coarse.gd", "res://src/terrain/voxel_lod.gd", "res://src/terrain/voxel_consts.gd",
	"res://src/terrain/voxel_shape.gd", "res://src/terrain/voxel_runs.gd", "res://src/terrain/terrain_weights.gd",
	"res://src/terrain/terrain_blend.gd", "res://src/terrain/seam_wrap.gd", "res://src/terrain/native_builder.gd",
	"res://src/terrain/fresh_water_mesh.gd", "res://src/terrain/biome_blend.gd", "res://src/terrain/boulders_rules.gd",
	"res://src/terrain/ore_field.gd", "res://src/terrain/world_shape.gd", "res://src/terrain/hydrology.gd",
	"res://src/terrain/edit_remesh.gd", "res://src/core/mesh_util.gd", "res://src/terrain/voxel_slice.gd",
	"res://src/terrain/ground_cover_rules.gd",   # the cached `cover_plan` is planned by these rules
]
const TERRAIN_MATERIAL_DIR := "res://godot/terrain_materials/"
const DEFAULT_MAX_BYTES := 512 * 1024 * 1024

var root: String
var max_bytes: int = DEFAULT_MAX_BYTES
var hits: int = 0
var misses: int = 0

var _mutex := Mutex.new()
var _files: Dictionary = {}   # "layer/rx.rz" -> RegionLayerFile
var _lru: Dictionary = {}     # "layer/rx.rz#idx" -> bytes; insertion order is recency, oldest first
var _keys: Dictionary = {}    # "layer/rx.rz#idx" -> the key this cache last wrote there (absent after a scan)
var _bytes: int = 0
## Phase 319: false until the files on disk are counted (`_scan`, on a worker when `async_scan`); a probe of a chunk
## no counted entry covers is a miss without touching its region file once the scan is done.
var _scanned := false
## Probes that had to read a region file (the key index could not answer): what the suite watches.
var region_probes: int = 0
var _tasks: Array = []

func _init(dir: String, cap: int = DEFAULT_MAX_BYTES, async_scan: bool = false) -> void:
	root = dir if dir.ends_with("/") else dir + "/"
	max_bytes = cap
	DirAccess.make_dir_recursive_absolute(root)
	if async_scan:
		run_async(_scan)
	else:
		_scan()

func bytes() -> int:
	return _bytes

func entry_count() -> int:
	return _lru.size()

## The key a build's inputs make: the generator's versions, the mesher's, and the build's own signature.
static func key_of(parts: Array) -> int:
	var h := str([TerrainSliceScript.WORLDGEN_VERSION, TerrainSliceScript.worldgen_fingerprint(), mesher_digest(), parts]).sha256_text()
	return h.substr(0, 15).hex_to_int()

static var _digest := ""
static var _digest_mutex := Mutex.new()
## The digest of the mesher scripts and the terrain material table, computed once (the suite sets `_digest` to test a change).
static func mesher_digest() -> String:
	_digest_mutex.lock()
	if _digest == "":
		var parts: Array = []
		var paths: Array = MESHER_SOURCES.duplicate()
		var d := DirAccess.open(TERRAIN_MATERIAL_DIR)
		if d != null:
			var names := Array(d.get_files())
			names.sort()
			for n in names:
				paths.append(TERRAIN_MATERIAL_DIR + str(n))
		for path in paths:
			var h := FileAccess.get_sha256(path)
			parts.append([path, h if h != "" else "unreadable"])
		# An export may remap or compile the sources (unreadable above) and the native builder is not a script:
		# the game version and the extension binary keep a release from reusing the last release's meshes.
		parts.append(str(ProjectSettings.get_setting("application/config/version", "")))
		parts.append(build_id())
		parts.append(_native_digest())
		_digest = str(parts).sha256_text()
	var out := _digest
	_digest_mutex.unlock()
	return out

## #841: an id baked into the export (`application/config/build_id`, set by the release build; the `NIHON_BUILD_ID`
## environment variable stands in for it), so an exported build whose sources are unreadable and whose version string
## did not change still keys its meshes by the build. "" when none is set.
static func build_id() -> String:
	var id := str(ProjectSettings.get_setting("application/config/build_id", ""))
	return id if id != "" else OS.get_environment("NIHON_BUILD_ID")

static func _native_digest() -> String:
	var out: Array = []
	for g in ["res://native/", "res://bin/"]:
		var d := DirAccess.open(g)
		if d == null:
			continue
		var names := Array(d.get_files())
		names.sort()
		for n in names:
			if str(n).get_extension() in ["so", "dll", "dylib", "wasm"]:
				out.append([n, FileAccess.get_sha256(g + str(n))])
	return str(out)

## A key for a layer that does not depend on the mesher.
static func gen_key_of(parts: Array) -> int:
	var h := str([TerrainSliceScript.WORLDGEN_VERSION, TerrainSliceScript.worldgen_fingerprint(), parts]).sha256_text()
	return h.substr(0, 15).hex_to_int()

func _file_name(layer: String, chunk: Vector2i) -> String:
	var r := RegionLayerFile.region_of(chunk)
	return "%s.%d.%d" % [layer, r.x, r.y]

func _file(layer: String, chunk: Vector2i) -> RegionLayerFile:
	var n := _file_name(layer, chunk)
	var f: RegionLayerFile = _files.get(n)
	if f == null:
		f = RegionLayerFile.new(root + n + ".bin")
		_files[n] = f
	return f

func _lru_key(layer: String, chunk: Vector2i) -> String:
	return "%s#%d" % [_file_name(layer, chunk), RegionLayerFile.index_of(chunk)]

func _scan() -> void:
	var d := DirAccess.open(root)
	if d == null:
		return
	# Least recently written files first, so a restart evicts what an earlier session touched last, not
	# whatever the directory listing happens to put first.
	var names: Array = []
	for fname in d.get_files():
		if fname.ends_with(".bin"):
			names.append([FileAccess.get_modified_time(root + fname), fname])
	names.sort()
	for pair in names:
		var fname: String = pair[1]
		var n := fname.trim_suffix(".bin")
		_mutex.lock()
		var open_f: RegionLayerFile = _files.get(n)   # #841: a file a write or probe opened is read through that instance, under the lock, once
		var es: Dictionary = open_f.entries() if open_f != null else {}
		_mutex.unlock()
		var f: RegionLayerFile = null
		if open_f == null:
			f = RegionLayerFile.new(root + fname)
			es = f.entries()   # reads the file's header: outside the cache's lock
		_mutex.lock()
		if f != null and not _files.has(n):   # opened meanwhile: keep that instance, one per file
			_files[n] = f
		for idx in es:
			var lk := "%s#%d" % [n, idx]
			if _lru.has(lk):
				continue   # written while the scan ran: that entry is fresher than the header the scan read
			_lru[lk] = int(es[idx])
			_bytes += int(es[idx])
		_mutex.unlock()
	_mutex.lock()
	_scanned = true
	_mutex.unlock()

## True when the entry for `chunk` carries `key`.
## Phase 319: answered from the key index (what this cache wrote, or has already confirmed) and, once the scan is done,
## from the entry table (no entry there is a miss) without a region file read; only an entry of an earlier session
## whose key is not known yet reads its 16-byte head, and remembers the answer.
func probe(layer: String, chunk: Vector2i, key: int) -> bool:
	_mutex.lock()
	var k := _lru_key(layer, chunk)
	if _keys.has(k):
		var known: bool = int(_keys[k]) == key
		_mutex.unlock()
		return known
	if _scanned and not _lru.has(k):
		_mutex.unlock()
		return false
	var f := _file(layer, chunk)
	region_probes += 1
	_mutex.unlock()
	var ok := f.has(RegionLayerFile.index_of(chunk), key)
	if ok:
		_mutex.lock()
		if _lru.has(k):
			_keys[k] = key
		_mutex.unlock()
	return ok

## The raw bytes stored for `chunk`, or empty. A hit makes the entry the most recently used.
func read(layer: String, chunk: Vector2i, key: int) -> PackedByteArray:
	_mutex.lock()
	var f := _file(layer, chunk)
	_mutex.unlock()
	var out := f.get_entry(RegionLayerFile.index_of(chunk), key)
	_mutex.lock()
	if out.is_empty():
		misses += 1
	else:
		hits += 1
		var k := _lru_key(layer, chunk)
		if _lru.has(k):
			var b: int = _lru[k]
			_lru.erase(k)
			_lru[k] = b
	_mutex.unlock()
	return out

func write(layer: String, chunk: Vector2i, key: int, data: PackedByteArray) -> bool:
	_mutex.lock()
	var f := _file(layer, chunk)
	_mutex.unlock()
	var idx := RegionLayerFile.index_of(chunk)
	var ok := f.put(idx, key, data)
	var now := f.entry_bytes(idx)
	_mutex.lock()
	var k := _lru_key(layer, chunk)
	if _lru.has(k):
		_bytes -= int(_lru[k])
		_lru.erase(k)
	# What is on disk now is counted, also when the put failed and left the older entry in place.
	if now > 0:
		_lru[k] = now
		_bytes += now
		if ok:
			_keys[k] = key
	else:
		_keys.erase(k)
	var evict := _evict_over_cap(k)
	_mutex.unlock()
	# Removed only while the slot still holds the key the eviction chose: a rewrite that raced in between keeps
	# its newer entry. An entry from an earlier session (its key unknown) is removed outright.
	for e in evict:
		if int(e[2]) != 0:
			e[0].remove_if_key(e[1], e[2])
		else:
			e[0].remove(e[1])
	return ok

## Drops the entry for `chunk`; with a `key` only while it still carries that key (a newer write is kept).
func invalidate(layer: String, chunk: Vector2i, key: int = 0) -> void:
	_mutex.lock()
	var f := _file(layer, chunk)
	_mutex.unlock()
	var idx := RegionLayerFile.index_of(chunk)
	if key != 0:
		if not f.remove_if_key(idx, key):
			return
	else:
		f.remove(idx)
	_mutex.lock()
	var k := _lru_key(layer, chunk)
	if _lru.has(k):
		_bytes -= int(_lru[k])
		_lru.erase(k)
	_keys.erase(k)
	_mutex.unlock()

## Entries to remove so the layer files fit `max_bytes`, oldest first, never `keep`. Caller holds the mutex.
func _evict_over_cap(keep: String) -> Array:
	var out: Array = []
	for k in _lru.keys():
		if _bytes <= max_bytes:
			break
		if k == keep:
			continue
		var parts: PackedStringArray = (k as String).split("#")
		_bytes -= int(_lru[k])
		_lru.erase(k)
		out.append([_files[parts[0]], int(parts[1]), int(_keys.get(k, 0))])
		_keys.erase(k)
	return out

## Queue `job` on a worker; `flush` waits for every one.
func run_async(job: Callable) -> void:
	# Reap finished tasks: an id never waited on keeps its task record alive, one per chunk written.
	var live: Array = []
	for t in _tasks:
		if WorkerThreadPool.is_task_completed(t):
			WorkerThreadPool.wait_for_task_completion(t)
		else:
			live.append(t)
	_tasks = live
	_tasks.append(WorkerThreadPool.add_task(job, false, "chunk disk cache"))

func flush() -> void:
	var ts := _tasks
	_tasks = []
	for t in ts:
		WorkerThreadPool.wait_for_task_completion(t)

## Delete every file.
func clear() -> void:
	flush()
	for n in _files:
		(_files[n] as RegionLayerFile).drop()
	_files.clear()
	_lru.clear()
	_keys.clear()
	_bytes = 0

# ---- encoding ------------------------------------------------------------------------------------

## A build result as bytes. `{}` when it holds something plain data cannot carry. Collision shapes are not
## stored: their faces are (`collision`, or one list per quadrant), and `decode` makes the shapes again.
static func encode(arrays: Dictionary, heightmap: Array) -> PackedByteArray:
	var plain := {}
	var parts: Array = []
	for k in arrays:
		var v: Variant = arrays[k]
		if k == "shape":
			continue
		if k == "shape_parts":
			for s in (v as Array):   # shapes (main-thread callers) or their faces already read (a worker's snapshot)
				if s is ConcavePolygonShape3D:
					parts.append((s as ConcavePolygonShape3D).get_faces())
				elif s is PackedVector3Array:
					parts.append(s)
				else:
					return PackedByteArray()
			continue
		if v is Object:
			return PackedByteArray()
		plain[k] = v
	var had_shape := arrays.has("shape")
	return var_to_bytes({ "a": plain, "h": heightmap, "s": had_shape, "p": parts })

## `{ arrays, heightmap }`, or `{}` when the bytes are not a result `encode` made (or, with `map_size`, when the
## heightmap has another size). Phase 398: everything is checked before the first shape is made. This runs on a worker,
## and a shape made and then refused was freed there, which frees its RID on the physics server from the wrong thread.
static func decode(raw: PackedByteArray, map_size: int = -1) -> Dictionary:
	if raw.is_empty():
		return {}
	var d: Variant = bytes_to_var(raw)
	if not d is Dictionary or not (d as Dictionary).get("a") is Dictionary or not (d as Dictionary).get("h") is Array:
		return {}
	if map_size >= 0 and (d["h"] as Array).size() != map_size:
		return {}
	for h in d["h"]:   # the meshers size their buffers from these, on this build and every later rebuild
		if not VoxelConsts.edit_height_ok(h):
			return {}
	var arrays: Dictionary = (d as Dictionary)["a"]
	var had_shape: Variant = d.get("s", false)
	var parts: Variant = d.get("p", [])
	if not had_shape is bool or not parts is Array or (had_shape and not _is_faces(arrays.get("collision"))):
		return {}
	for faces in parts:
		if not _is_faces(faces):
			return {}
	if had_shape:
		arrays["shape"] = VoxelMesh.collision_shape(arrays["collision"])
	if not (parts as Array).is_empty():
		arrays["shape_parts"] = (parts as Array).map(func(faces: PackedVector3Array) -> ConcavePolygonShape3D: return VoxelMesh.collision_shape(faces))
	return { "arrays": arrays, "heightmap": d["h"] }

## Whole triangles: what `ConcavePolygonShape3D.set_faces` takes.
static func _is_faces(v: Variant) -> bool:
	return v is PackedVector3Array and (v as PackedVector3Array).size() % 3 == 0
