extends "res://src/tests/test_support.gd"
## Phase 244 — the chunk cache on disk: the region layer file (sector table, keys, growth, removal), the
## encoding of a build result, the byte cap with least-recently-used eviction, a revisit attaching from disk
## and the host's generated heightmaps.

const RegionLayerFile := preload("res://src/persistence/region_layer_file.gd")
const DiskChunkCache := preload("res://src/terrain/disk_chunk_cache.gd")
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")
const ChunkBuildQueue := preload("res://src/terrain/chunk_build_queue.gd")

func register() -> void:
	_run_test("disk cache: region file round trip, wrong key is a miss", _test_file_roundtrip)
	_run_test("disk cache: region file entry that grows moves and the gap closes", _test_file_grow_and_remove)
	_run_test("disk cache: region file damage is a miss, never an error", _test_file_damage)
	_run_test("disk cache: a corrupt entry is refused before any physics shape is made (Phase 398)", _test_corrupt_entry_makes_no_shape)
	_run_test("disk cache: an edit whose height is outside the world is dropped, so no column asks for a huge buffer (Phase 398)", _test_edit_heights_bounded)
	_run_test("disk cache: encode and decode keep arrays, shapes and heightmap", _test_encode_roundtrip)
	_run_test("disk cache: every key part changes the key", _test_key_parts)
	_run_test("disk cache: the byte cap evicts the least recently used entries", _test_lru_cap)
	_run_test("disk cache: invalidate with a key keeps a newer entry", _test_invalidate_keyed)
	_run_test("disk cache: a revisit attaches from disk and matches a fresh build", _test_revisit_from_disk)
	_run_test("disk cache: an edit makes the entry a miss", _test_edit_invalidates)
	_run_test("disk cache: the world seed is part of the mesh key", _test_mesh_key_has_seed)
	_run_test("disk cache: a build is stored under the key of the state it was dispatched from (#679)", _test_key_at_dispatch)
	_run_test("disk cache: a later session reads the generator's heightmap instead of generating", _test_gen_layer)
	_run_test("disk cache: a changed mesher script digest changes the mesh key, not the gen key (#759)", _test_mesher_digest)
	_run_test("disk cache: the digest carries the export's build id (#841)", _test_digest_build_id)
	_run_test("disk cache: probe answers from the key index without reading a region file (#759)", _test_probe_index)
	_run_test("disk cache: a generated heightmap is written by a cache worker after the build, once (#759)", _test_gen_write_deferred)
	_run_test("disk cache: a short heightmap is never stored (the native builders read it unchecked)", _test_short_heightmap_not_stored)
	_run_test("disk cache: the playtest and each save get their own cache folders", _test_cache_dirs)

func _dir() -> String:
	var d := "user://test_chunk_disk_cache/%d/" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(d)
	return d

func _rm(d: String) -> void:
	var da := DirAccess.open(d)
	if da == null:
		return
	for f in da.get_files():
		DirAccess.remove_absolute(d + f)
	for sub in da.get_directories():
		_rm(d + sub + "/")
	DirAccess.remove_absolute(d)

func _bytes(n: int, seed_v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	for i in n:
		b[i] = (i * 7 + seed_v) % 251
	return b

func _free_rig(rig: Dictionary) -> void:
	for k in ["cm", "voxel", "terrain", "player"]:
		if rig.has(k) and is_instance_valid(rig[k]):
			rig[k].free()

func _test_file_roundtrip() -> void:
	var d := _dir()
	var f := RegionLayerFile.new(d + "r.bin")
	var a := _bytes(5000, 1)
	assert_true(f.put(3, 111, a), "stored")
	assert_eq(f.get_entry(3, 111), a, "read back")
	assert_true(f.get_entry(3, 112).is_empty(), "another key is a miss")
	assert_true(f.get_entry(4, 111).is_empty(), "an absent slot is a miss")
	assert_true(f.has(3, 111) and not f.has(3, 5), "has() checks the key")
	var again := RegionLayerFile.new(d + "r.bin")
	assert_eq(again.get_entry(3, 111), a, "a new object over the same file reads it")
	assert_eq(RegionLayerFile.index_of(Vector2i(-1, -1)), 1023, "index wraps by region")
	assert_false(f.put(5, 1, _random_bytes(1500000)), "an entry over 255 sectors is refused")
	_rm(d)

func _random_bytes(n: int) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var b := PackedByteArray()
	b.resize(n)
	for i in n:
		b[i] = rng.randi() & 255
	return b

func _test_file_grow_and_remove() -> void:
	var d := _dir()
	var f := RegionLayerFile.new(d + "r.bin")
	var small := _random_bytes(3000)
	var other := _random_bytes(9000)
	f.put(0, 1, small)
	f.put(1, 2, other)
	f.put(2, 3, small)
	var big := _random_bytes(20000)
	assert_true(f.put(0, 1, big), "an entry that outgrows its sectors is moved")
	assert_eq(f.get_entry(0, 1), big, "the grown entry reads")
	assert_eq(f.get_entry(1, 2), other, "its neighbours survive the gap closing")
	assert_eq(f.get_entry(2, 3), small, "and the one after them")
	var size_before := FileAccess.get_file_as_bytes(d + "r.bin").size()
	f.remove(1)
	assert_true(f.get_entry(1, 2).is_empty(), "removed")
	assert_eq(f.get_entry(0, 1), big, "entries before the removed one are intact")
	assert_eq(f.get_entry(2, 3), small, "entries after it slid down intact")
	assert_true(FileAccess.get_file_as_bytes(d + "r.bin").size() < size_before, "the file shrank")
	assert_true(RegionLayerFile.new(d + "r.bin").get_entry(2, 3) == small, "and the table on disk matches")
	_rm(d)

func _test_file_damage() -> void:
	var d := _dir()
	var f := RegionLayerFile.new(d + "r.bin")
	f.put(0, 1, _bytes(6000, 3))
	var fa := FileAccess.open(d + "r.bin", FileAccess.WRITE)
	fa.store_buffer(_bytes(100, 9))   # a torn header
	fa.close()
	var g := RegionLayerFile.new(d + "r.bin")
	assert_true(g.get_entry(0, 1).is_empty(), "a short file is a miss")
	assert_true(g.put(0, 1, _bytes(100, 4)), "and is writable again")
	assert_eq(g.get_entry(0, 1), _bytes(100, 4), "after a rewrite")
	var h := FileAccess.open(d + "r.bin", FileAccess.READ_WRITE)
	h.seek(RegionLayerFile.SECTOR + 20)
	h.store_buffer(_bytes(30, 5))   # garbage inside the compressed bytes
	h.close()
	assert_true(RegionLayerFile.new(d + "r.bin").get_entry(0, 1).is_empty(), "a damaged entry is a miss")
	var k := RegionLayerFile.new(d + "r.bin")
	k.put(0, 1, _bytes(100, 4))
	var big := FileAccess.open(d + "r.bin", FileAccess.READ_WRITE)
	big.seek(RegionLayerFile.SECTOR + 12)
	big.store_32(0xFFFFFFF0)   # a raw size of ~4 GB under a key that still matches
	big.close()
	assert_true(RegionLayerFile.new(d + "r.bin").get_entry(0, 1).is_empty(), "a raw size over the cap is a miss, not a huge decompress")
	_rm(d)

func _test_encode_roundtrip() -> void:
	var faces := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)])
	var arrays := { "vertices": faces, "lod": 1, "collision": faces, "shape": VoxelMesh.collision_shape(faces) }
	var hm: Array = [1.0, 2.5, 3.0]
	var d := DiskChunkCache.decode(DiskChunkCache.encode(arrays, hm))
	assert_eq(d["heightmap"], hm, "heightmap")
	assert_eq(d["arrays"]["vertices"], faces, "vertices")
	assert_true(d["arrays"]["shape"] is ConcavePolygonShape3D and (d["arrays"]["shape"] as ConcavePolygonShape3D).get_faces() == faces, "the shape is made again from the faces")
	var split := { "collision": faces, "shape_parts": [VoxelMesh.collision_shape(faces), VoxelMesh.collision_shape(faces)] }
	var s := DiskChunkCache.decode(DiskChunkCache.encode(split, hm))
	assert_eq((s["arrays"]["shape_parts"] as Array).size(), 2, "quadrant shapes too")
	assert_true(DiskChunkCache.encode({ "node": RefCounted.new() }, hm).is_empty(), "an object that cannot be stored refuses the entry")
	assert_true(DiskChunkCache.decode(_bytes(40, 2)).is_empty(), "garbage decodes to nothing")

func _test_corrupt_entry_makes_no_shape() -> void:
	var tri := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)])
	var hm: Array = [1.0, 2.0]
	var bytes := func(d: Dictionary) -> PackedByteArray: return var_to_bytes(d)
	var whole := { "a": { "collision": tri }, "h": hm, "s": true, "p": [tri, tri] }
	var good := DiskChunkCache.decode(bytes.call(whole), 2)
	assert_eq((good["arrays"]["shape_parts"] as Array).size(), 2, "a whole entry decodes")
	good = {}
	var broken: Dictionary = {
		"a part that is no face list": { "p": [tri, "x"] }, "a part of no whole triangle": { "p": [tri, tri.slice(0, 2)] },
		"parts that are no list": { "p": 3 }, "no collision faces": { "a": {} }, "a shape flag that is no flag": { "s": [] },
		"a map of another size": { "h": [1.0] }, "a map that is no list": { "h": 5 }, "arrays that are no table": { "a": [] },
	}
	for what in broken:
		var before := int(Performance.get_monitor(Performance.OBJECT_COUNT))
		var d := DiskChunkCache.decode(bytes.call(whole.merged(broken[what], true)), 2)
		assert_true(d.is_empty(), "%s is refused" % what)
		assert_eq(int(Performance.get_monitor(Performance.OBJECT_COUNT)), before, "leaving nothing behind")
	# A refused shape would be freed before it could be counted, so the order is pinned in the source: every refusal
	# comes before the first shape.
	var source := FileAccess.get_file_as_string("res://src/terrain/disk_chunk_cache.gd")
	source = source.substr(source.find("static func decode("))
	source = source.left(source.find("static func _is_faces("))
	assert_true(source.rfind("return {}") < source.find("collision_shape("), "every check comes before the first shape")

func _test_edit_heights_bounded() -> void:
	const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
	const RegionStore := preload("res://src/persistence/region_store.gd")
	var was_quiet: bool = Diag.quiet
	Diag.quiet = true
	var v := VoxelSlice.new()
	add_child(v)
	var ok := { "op": "add", "bottom": 1.0, "top": 2.0, "material": "" }
	for bad in [1.0e12, -1.0e12, INF, -INF, NAN, "x", null, [], {}]:
		for side in ["bottom", "top"]:
			var op := ok.duplicate()
			op[side] = bad
			assert_eq(v._normalise_ops([op, ok]).size(), 1, "%s %s is dropped, the good edit beside it kept" % [side, bad])
	assert_eq(v._normalise_ops([{ "op": "remove", "bottom": VoxelConsts.BEDROCK_DEPTH, "top": VoxelConsts.MAX_HEIGHT }]).size(), 1,
		"the whole height of the world is allowed")
	assert_true(VoxelConsts.build_ceiling() <= VoxelConsts.EDIT_MAX_Y, "the ceiling is inside")
	assert_true(is_nan(RegionStore.legacy_height_of(1.0e12)) and is_nan(RegionStore.legacy_height_of("-1e12")), "an old save's bare height too")
	assert_eq(RegionStore.legacy_height_of(12.5), 12.5, "a real one reads")
	assert_true(NetworkingSlice.NetPackets.edit_span_of({ "edit_span": [1, 2, 0.0, 1.0e12] }).is_empty(), "and the span a packet names")
	v.free()
	Diag.quiet = was_quiet

func _test_key_parts() -> void:
	var base := DiskChunkCache.key_of([1, [0], [5]])
	assert_true(base != DiskChunkCache.key_of([4, [0], [5]]), "the level")
	assert_true(base != DiskChunkCache.key_of([1, [9], [5]]), "an edit digest")
	assert_true(base != DiskChunkCache.key_of([1, [0], [6]]), "a generation record")
	assert_eq(base, DiskChunkCache.key_of([1, [0], [5]]), "the same inputs, the same key")
	assert_true(DiskChunkCache.key_of([1]) != DiskChunkCache.gen_key_of([1]), "the mesher version is in the mesh key only")

func _test_lru_cap() -> void:
	var d := _dir()
	var c := DiskChunkCache.new(d, 3 * RegionLayerFile.SECTOR)   # room for three one-sector entries
	for i in 3:
		c.write("mesh", Vector2i(i, 0), 10 + i, _random_bytes(300))
	assert_eq(c.entry_count(), 3, "three fit")
	assert_false(c.read("mesh", Vector2i(0, 0), 10).is_empty(), "touch the first one")
	c.write("mesh", Vector2i(3, 0), 13, _random_bytes(300))
	assert_true(c.bytes() <= c.max_bytes, "within the cap")
	assert_true(c.read("mesh", Vector2i(1, 0), 11).is_empty(), "the least recently used entry went")
	assert_false(c.read("mesh", Vector2i(0, 0), 10).is_empty(), "the touched one stayed")
	assert_false(c.read("mesh", Vector2i(3, 0), 13).is_empty(), "and the new one")
	var reopened := DiskChunkCache.new(d, 3 * RegionLayerFile.SECTOR)
	assert_eq(reopened.entry_count(), 3, "a new session finds the entries on disk")
	reopened.write("mesh", Vector2i(4, 0), 14, _random_bytes(300))
	assert_true(reopened.bytes() <= reopened.max_bytes and reopened.entry_count() == 3, "it evicts entries whose key it never wrote")
	# An eviction decided before a rewrite of the same slot leaves the newer entry (follow-up #679).
	var ch := Vector2i(4, 0)
	reopened.max_bytes = 0
	reopened._mutex.lock()
	var evict: Array = reopened._evict_over_cap("")
	reopened._mutex.unlock()
	var mine: Array = evict.filter(func(e: Array) -> bool: return int(e[1]) == RegionLayerFile.index_of(ch))
	assert_eq(int(mine[0][2]), 14, "the eviction carries the key it saw")
	(mine[0][0] as RegionLayerFile).put(RegionLayerFile.index_of(ch), 15, _random_bytes(300))   # the racing rewrite
	(mine[0][0] as RegionLayerFile).remove_if_key(mine[0][1], mine[0][2])
	assert_false(reopened.read("mesh", ch, 15).is_empty(), "the newer entry survives the stale eviction")
	c.clear()
	assert_eq(c.bytes(), 0, "clear empties it")
	_rm(d)

func _test_invalidate_keyed() -> void:
	var d := _dir()
	var c := DiskChunkCache.new(d)
	var ch := Vector2i(2, 2)
	c.write("mesh", ch, 21, _random_bytes(300))
	c.write("mesh", ch, 22, _random_bytes(300))   # a newer build replaced it
	c.invalidate("mesh", ch, 21)   # the reader of the old key found it damaged
	assert_false(c.read("mesh", ch, 22).is_empty(), "the newer entry survives a stale invalidate")
	c.invalidate("mesh", ch, 22)
	assert_true(c.read("mesh", ch, 22).is_empty(), "the matching key drops it")
	assert_eq(c.bytes(), 0, "bytes follow")
	_rm(d)

func _test_revisit_from_disk() -> void:
	var d := _dir()
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	cm._m1.disk_cache = DiskChunkCache.new(d)
	var chunk := Vector2i(0, 0)
	cm.load_chunk(chunk)
	_wait_for_builds(cm)
	cm._m1.disk_cache.flush()
	var fresh: Dictionary = cm.chunk_cache()._entries[cm._chunk_key(chunk)]
	assert_true(cm._m1.disk_cache.entry_count() >= 1, "the build was written")
	cm.unload_chunk(chunk)
	cm.chunk_cache().clear()   # a new session: nothing in memory
	cm.load_chunk(chunk)
	assert_false(cm._builds.is_empty(), "a decode task waits to attach")
	_wait_for_builds(cm)
	assert_true(cm.is_chunk_built(chunk), "built")
	assert_eq(cm._m1.disk_attaches, 1, "from the disk cache")
	var again: Dictionary = cm.chunk_cache()._entries[cm._chunk_key(chunk)]
	assert_eq(again["arrays"]["vertices"], fresh["arrays"]["vertices"], "the same vertices as the fresh build")
	assert_eq(again["heightmap"], fresh["heightmap"], "and heightmap")
	_free_rig(rig)
	_rm(d)

func _test_edit_invalidates() -> void:
	var d := _dir()
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	cm._m1.disk_cache = DiskChunkCache.new(d)
	var chunk := Vector2i(0, 0)
	cm.load_chunk(chunk)
	_wait_for_builds(cm)
	cm._m1.disk_cache.flush()
	cm.unload_chunk(chunk)
	cm.chunk_cache().clear()
	var top := voxel.get_voxel_height_at(Vector2(5.25, 5.25))
	voxel.apply_edits({ VoxelSlice._tile_key(Vector2i(10, 10)): [{ "op": "add", "bottom": top, "top": top + 0.5, "material": "Ferrite" }] })
	cm.load_chunk(chunk)
	_wait_for_builds(cm)
	assert_eq(cm._m1.disk_attaches, 0, "an edit made while it was away: the disk entry is a miss and the chunk builds")
	assert_true(cm.is_chunk_built(chunk), "built")
	assert_true(voxel._query.edit_digest(chunk) != 0 and voxel._query.edit_digest(Vector2i(5, 5)) == 0, "the digest is per chunk, 0 without edits")
	_free_rig(rig)
	_rm(d)

func _test_mesh_key_has_seed() -> void:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	rig['terrain'].set_world_seed(1)
	var a: int = DiskChunkCache.key_of(cm._m1.disk_signature(Vector2i(1, 1), 0))
	rig['terrain'].set_world_seed(2)
	var b: int = DiskChunkCache.key_of(cm._m1.disk_signature(Vector2i(1, 1), 0))
	assert_true(a != b, "another world seed is another mesh key")
	_free_rig(rig)

func _test_gen_layer() -> void:
	var d := _dir()
	var chunk := Vector2i(1, 1)
	var first := _gen_once(d, chunk)
	assert_eq(first[1], 0, "the first session found nothing")
	var second := _gen_once(d, chunk)
	assert_eq(second[1], 1, "a later session read the stored map")
	assert_eq(second[0], first[0], "the same heightmap")
	_rm(d)

## [heightmap, gen hits] after one build of `chunk` with a gen cache in `dir`.
func _gen_once(dir: String, chunk: Vector2i) -> Array:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	cm._m1.gen_cache = DiskChunkCache.new(dir)
	rig['terrain'].set_world_seed(4242)
	cm.load_chunk(chunk)
	_wait_for_builds(cm)
	cm._m1.gen_cache.flush()
	var hm: Array = cm.chunk_cache()._entries[cm._chunk_key(chunk)]["heightmap"].duplicate()
	var hits: int = cm._m1.gen_cache.hits
	_free_rig(rig)
	return [hm, hits]

func _test_cache_dirs() -> void:
	assert_eq(ChunkBuildQueue.mesh_cache_dir(PackedStringArray()), "user://cache/chunks/", "the player's mesh cache")
	assert_eq(ChunkBuildQueue.mesh_cache_dir(PackedStringArray(["--playtest-bot"])), "user://playtest/cache/chunks/", "the playtest never clears the player's cache")
	assert_eq(ChunkBuildQueue.gen_cache_dir("user://saves/server/regions/"), "user://saves/server/cache/gen/", "beside regions/, which /regen world moves aside")
	assert_eq(ChunkBuildQueue.gen_cache_dir("user://playtest/server/regions/"), "user://playtest/server/cache/gen/", "per save")

## #679 — `disk_note` computed the key at attach. An edit or a new record landing while the worker ran stored the
## mesh built from the old state under the new state's key, so the next visit attached a stale mesh as current.
func _test_key_at_dispatch() -> void:
	var d := _dir()
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	cm._m1.disk_cache = DiskChunkCache.new(d)
	var chunk := Vector2i(0, 0)
	cm.load_chunk(chunk)
	var entry: Dictionary = cm._builds.values()[0] if not cm._builds.is_empty() else {}
	var lod := int(entry.get("disk_lod", -1))
	assert_true(entry.has("disk_key"), "a dispatched build carries its disk key")
	assert_eq(entry.get("disk_key", null), DiskChunkCache.key_of(cm._m1.disk_signature(chunk, lod)), "the key of the state it read")
	_wait_for_builds(cm)
	cm._m1.disk_cache.flush()
	var fresh: Dictionary = cm.chunk_cache()._entries[cm._chunk_key(chunk)]
	var before: int = DiskChunkCache.key_of(cm._m1.disk_signature(chunk, lod))
	var top := voxel.get_voxel_height_at(Vector2(5.25, 5.25))
	voxel.apply_edits({ VoxelSlice._tile_key(Vector2i(10, 10)): [{ "op": "add", "bottom": top, "top": top + 0.5, "material": "Ferrite" }] })
	var after: int = DiskChunkCache.key_of(cm._m1.disk_signature(chunk, lod))
	assert_true(after != before, "the edit changes the key")
	var layer: String = cm._m1.mesh_layer(lod)
	# The pre-edit build attaching after the edit: it is stored under the pre-edit key, never the post-edit one.
	cm._m1.disk_note(chunk, lod, fresh["arrays"], fresh["heightmap"], { "disk_key": before, "disk_lod": lod })
	cm._m1.disk_cache.flush()
	assert_false(cm._m1.disk_cache.probe(layer, chunk, after), "the old mesh is not filed under the new state's key")
	assert_true(cm._m1.disk_cache.probe(layer, chunk, before), "it stays under the key of the state it was built from")
	var count: int = cm._m1.disk_cache.entry_count()
	cm._m1.disk_note(chunk, lod, fresh["arrays"], fresh["heightmap"], {})
	cm._m1.disk_note(chunk, lod, fresh["arrays"], fresh["heightmap"], { "disk_key": after, "disk_lod": lod + 1 })
	cm._m1.disk_cache.flush()
	assert_eq(cm._m1.disk_cache.entry_count(), count, "a build with no dispatch key, or back at another level, is not stored")
	assert_false(cm._m1.disk_cache.probe(layer, chunk, after), "so the new key stays a miss")
	_free_rig(rig)
	_rm(d)

## A heightmap that is not a full chunk's is never filed (a revisit would hand it to the native builders, which read it unchecked).
func _test_short_heightmap_not_stored() -> void:
	var d := _dir()
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	cm._m1.disk_cache = DiskChunkCache.new(d)
	var chunk := Vector2i(0, 0)
	cm.load_chunk(chunk)
	var lod := int(cm._builds.values()[0].get("disk_lod", 1))
	_wait_for_builds(cm)
	cm._m1.disk_cache.flush()
	var fresh: Dictionary = cm.chunk_cache()._entries[cm._chunk_key(chunk)]
	var other := Vector2i(7, 7)
	var key := 12345
	cm._m1.disk_note(other, lod, fresh["arrays"], [1.0, 2.0], { "disk_key": key, "disk_lod": lod })
	cm._m1.disk_cache.flush()
	assert_false(cm._m1.disk_cache.probe(cm._m1.mesh_layer(lod), other, key), "a two-tile heightmap is not stored")
	cm._m1.disk_note(other, lod, fresh["arrays"], fresh["heightmap"], { "disk_key": key, "disk_lod": lod })
	cm._m1.disk_cache.flush()
	assert_true(cm._m1.disk_cache.probe(cm._m1.mesh_layer(lod), other, key), "a full one is")
	_free_rig(rig)
	_rm(d)

## #759 — the mesh key follows the mesher's files, not a number someone must remember to bump.
func _test_mesher_digest() -> void:
	var real := DiskChunkCache.mesher_digest()
	assert_true(real != "" and real == DiskChunkCache.mesher_digest(), "the digest is computed once and is stable")
	for path in DiskChunkCache.MESHER_SOURCES:
		assert_true(FileAccess.file_exists(path), "%s is a real mesher source" % path)
	var key := DiskChunkCache.key_of([1])
	var gen := DiskChunkCache.gen_key_of([1])
	DiskChunkCache._digest = "another digest, as after an edit to voxel_smooth.gd"
	assert_true(DiskChunkCache.key_of([1]) != key, "a different mesher digest is a different mesh key")
	assert_eq(DiskChunkCache.gen_key_of([1]), gen, "the generator's heightmap key does not follow the mesher")
	DiskChunkCache._digest = ""
	assert_eq(DiskChunkCache.key_of([1]), key, "the digest comes back from the files")

## #759 — a probe the cache can answer from what it wrote, or from its scanned entry table, never opens a region file.
func _test_probe_index() -> void:
	var d := _dir()
	var c := DiskChunkCache.new(d)
	c.write("mesh", Vector2i(3, 4), 77, _random_bytes(300))
	assert_true(c.probe("mesh", Vector2i(3, 4), 77), "a written key hits")
	assert_false(c.probe("mesh", Vector2i(3, 4), 78), "another key misses")
	assert_false(c.probe("mesh", Vector2i(9, 9), 1), "a chunk with no entry misses once the scan is done")
	assert_eq(c.region_probes, 0, "none of those read a region file")
	c.flush()
	var again := DiskChunkCache.new(d)   # an earlier session's entry: its key is not in the index yet
	assert_true(again.probe("mesh", Vector2i(3, 4), 77), "an entry of an earlier session hits")
	assert_eq(again.region_probes, 1, "it read the entry's head once")
	assert_true(again.probe("mesh", Vector2i(3, 4), 77), "and again")
	assert_eq(again.region_probes, 1, "the confirmed key is remembered")
	assert_false(again.probe("mesh", Vector2i(9, 9), 1), "no entry, no read")
	assert_eq(again.region_probes, 1, "still one read")
	var worker := DiskChunkCache.new(d, DiskChunkCache.DEFAULT_MAX_BYTES, true)   # scanned on a worker
	worker.flush()
	assert_eq(worker.entry_count(), 1, "the worker's scan counted the file's entry")
	_rm(d)

## #759 — the build job no longer writes its generated map; the finished result carries it and `flush_gen_write` files it once.
func _test_gen_write_deferred() -> void:
	var d := _dir()
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var gen := DiskChunkCache.new(d)
	cm._m1.gen_cache = gen
	var chunk := Vector2i(2, 3)
	var key := DiskChunkCache.gen_key_of([chunk])
	var hm: Array = [1.5, 2.5]
	var entry := { "result": [null, hm, 0, [gen, chunk, key, hm]] }
	assert_false(gen.probe("gen", chunk, key), "nothing is stored before the result is taken")
	assert_true(cm._m1.flush_gen_write(entry), "the carried map is queued")
	gen.flush()
	assert_true(gen.probe("gen", chunk, key), "and written by the worker")
	assert_false(cm._m1.flush_gen_write(entry), "a second look queues nothing")
	assert_false(cm._m1.flush_gen_write({ "result": [null, hm, 0] }), "a result with no carried map queues nothing")
	_free_rig(rig)
	_rm(d)

## #841 - an export whose sources are unreadable and whose version is unchanged still keys meshes by its build id.
func _test_digest_build_id() -> void:
	var old: Variant = ProjectSettings.get_setting("application/config/build_id", "")
	DiskChunkCache._digest = ""
	ProjectSettings.set_setting("application/config/build_id", "build-A")
	var a := DiskChunkCache.mesher_digest()
	var key_a := DiskChunkCache.key_of([1])
	DiskChunkCache._digest = ""
	ProjectSettings.set_setting("application/config/build_id", "build-B")
	var b := DiskChunkCache.mesher_digest()
	assert_eq(DiskChunkCache.build_id(), "build-B", "the build id is read from the project setting")
	assert_true(a != b, "another build id is another digest")
	assert_true(DiskChunkCache.key_of([1]) != key_a, "and another mesh key")
	DiskChunkCache._digest = ""
	ProjectSettings.set_setting("application/config/build_id", old)
	assert_eq(DiskChunkCache.key_of([1]) , DiskChunkCache.key_of([1]), "the digest settles again")
	DiskChunkCache._digest = ""
