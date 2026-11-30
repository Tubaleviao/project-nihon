extends "res://src/tests/test_support.gd"
## Phase 247 — ground cover placement: deterministic, filtered by material, slope, altitude and detail, thinning with distance.

const GroundCoverRules := preload("res://src/terrain/ground_cover_rules.gd")
const GroundCoverEmit := preload("res://src/terrain/ground_cover_emit.gd")
const GroundCover := preload("res://src/terrain/ground_cover.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")

func register() -> void:
	_run_test("ground cover: the same seed and tile give the same plants", _test_deterministic)
	_run_test("ground cover: nothing grows on rock, snow, sand, a dig, a placed block or the sea floor", _test_nothing_on)
	_run_test("ground cover: slope, altitude and detail filters hold", _test_filters)
	_run_test("ground cover: density falls with distance and ends at the fade", _test_distance)
	_run_test("ground cover: a thinned tile keeps a prefix of the full tile's plants", _test_ranked)
	_run_test("ground cover emit: same seed and chunk, same transforms, standing on the drawn surface", _test_emit_surface)
	_run_test("ground cover emit: nothing on rock, snow, a dig, a placed block, a cliff, the sea floor or a peak", _test_emit_filters)
	_run_test("ground cover emit: coarse chunks carry bushes only, and the density share thins the cells", _test_emit_lod_and_share)
	_run_test("ground cover: a chunk's cover is uploaded, fades with distance, and follows its chunk", _test_node_pipeline)
	_run_test("ground cover: a placed block or a dig re-emits the chunk without cover there", _test_node_edit)
	_run_test("ground cover: off on a headless boot and with a zero fade distance", _test_node_off)

func _site(over: Dictionary = {}) -> Dictionary:
	var s := { "biome": "TemperateGrassland", "material": "TerrainGrass", "slope_deg": 5.0, "altitude": 20.0, "lod": "full", "blocked": false }
	s.merge(over, true)
	return s

func _count(site: Dictionary, distance: float = 0.0, fade: float = 60.0, tiles: int = 200) -> int:
	var n := 0
	for x in tiles:
		n += GroundCoverRules.plants_in_tile(11, Vector2i(x, 3), site, distance, fade).size()
	return n

func _test_deterministic() -> void:
	var a := GroundCoverRules.plants_in_tile(5, Vector2i(10, -4), _site(), 1.0, 60.0)
	var b := GroundCoverRules.plants_in_tile(5, Vector2i(10, -4), _site(), 1.0, 60.0)
	assert_true(not a.is_empty(), "grass land grows something")
	assert_eq(str(a), str(b), "same seed and tile, same plants")
	assert_true(str(a) != str(GroundCoverRules.plants_in_tile(6, Vector2i(10, -4), _site(), 1.0, 60.0)), "another seed differs")
	for p: Dictionary in a:
		assert_true((p["offset"] as Vector2).x < 0.5 and (p["offset"] as Vector2).y < 0.5, "a plant stays inside its tile")

func _test_nothing_on() -> void:
	for m in ["TerrainRock", "TerrainSnow", "TerrainSand", "TerrainDirt", "TerrainMud", ""]:
		assert_eq(_count(_site({ "material": m })), 0, "nothing grows on %s" % m)
	assert_eq(_count(_site({ "blocked": true })), 0, "a placed block or mined tile has no cover")
	assert_eq(_count(_site({ "altitude": -3.0 })), 0, "nothing grows under water")
	assert_eq(_count(_site({ "biome": "Desert" })), 0, "a biome no kind lists has none")

func _test_filters() -> void:
	assert_true(_count(_site()) > 0, "flat grass grows")
	assert_eq(_count(_site({ "slope_deg": 70.0 })), 0, "nothing on a cliff")
	assert_eq(_count(_site({ "altitude": 5000.0 })), 0, "nothing above the altitude band")
	var full := _count(_site())
	var coarse := _count(_site({ "lod": "coarse" }))
	assert_true(coarse > 0 and coarse < full, "coarse chunks draw bushes only")
	for p: Dictionary in GroundCoverRules.plants_in_tile(1, Vector2i(2, 2), _site({ "lod": "coarse" }), 0.0, 60.0):
		assert_true(["Bush", "GlowBush"].has(str(p["kind"])), "only bushes on a coarse chunk")

func _test_distance() -> void:
	var near := _count(_site(), 2.0)
	var mid := _count(_site(), 30.0)
	var far := _count(_site(), 55.0)
	assert_true(near > mid and mid > far, "density falls with distance (%d, %d, %d)" % [near, mid, far])
	assert_eq(_count(_site(), 60.0), 0, "nothing at the fade distance")
	assert_eq(_count(_site(), 500.0), 0, "nothing past it")

func _test_ranked() -> void:
	var table := GroundCoverRules.kinds()
	var full := GroundCoverRules.ranked_plants(3, Vector2i(5, 5), _site(), table, 1.0)
	var half := GroundCoverRules.ranked_plants(3, Vector2i(5, 5), _site(), table, 0.5)
	assert_true(half.size() < full.size(), "half the share, fewer plants")
	for p: Dictionary in half:
		assert_true(float(p["thr"]) <= 0.5, "a plant kept at 0.5 has a threshold of at most 0.5")
		assert_true(full.any(func(q: Dictionary) -> bool: return str(q["kind"]) == str(p["kind"]) and q["offset"] == p["offset"]), "a thinned plant is one of the full tile's, not a moved one")

# --- emit: synthetic chunk meshes -------------------------------------------------------------------------------

## A chunk-local grid of 64 x 64 tiles: height `y0 + slope * x`, every vertex weighing `layer` fully. Returns the job.
func _job(y0: float, slope: float, material: String, over: Dictionary = {}) -> Dictionary:
	var layer := _layer(material)
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var idx := PackedInt32Array()
	var w0 := PackedByteArray()
	var w1 := PackedByteArray()
	for j in 65:
		for i in 65:
			v.append(Vector3(float(i) * 0.5, y0 + slope * float(i) * 0.5, float(j) * 0.5))
			n.append(Vector3(-slope, 1.0, 0.0).normalized())
			w0.append_array(PackedByteArray([0, 0, 0, 0]))
			w1.append_array(PackedByteArray([0, 0, 0, 0]))
			var target := w0 if layer < 4 else w1
			target[(v.size() - 1) * 4 + (layer % 4)] = 255
	for j in 64:
		for i in 64:
			var a := j * 65 + i
			idx.append_array(PackedInt32Array([a, a + 65, a + 1, a + 1, a + 65, a + 66]))
	var job := {
		"vertices": v, "normals": n, "indices": idx, "custom0": w0, "custom1": w1, "natural": v.size(), "local": true,
		"chunk": Vector2i(2, -3), "biome": "TemperateGrassland", "seed": 77, "full": true, "table": GroundCoverRules.kinds(),
		"layers": _layer_names(), "sea": WorldShape.sea_level(), "cap": 1.0, "tints": {},
	}
	job.merge(over, true)
	return job

func _layer_names() -> Array:
	var names: Array = []
	names.resize(TerrainWeights.LAYERS)
	names.fill("")
	for l: Dictionary in TerrainWeights.table()["layers"]:
		names[int(l["layer"])] = str(l["name"])
	return names

func _layer(material: String) -> int:
	return _layer_names().find(material)

func _above_sea(m: float) -> float:
	return WorldShape.sea_level() + m

## Every instance's origin as `[x, y, z]` rows, over all cells (or only cells of `group`, -1 = all).
func _origins(result: Dictionary, group: int = -1) -> Array:
	var out: Array = []
	for c: Dictionary in result["cells"]:
		if group >= 0 and int(c["group"]) != group:
			continue
		var b: PackedFloat32Array = c["buffer"]
		for i in int(c["count"]):
			out.append(Vector3(b[i * 16 + 3], b[i * 16 + 7], b[i * 16 + 11]))
	return out

func _count_of(result: Dictionary) -> int:
	var n := 0
	for c: Dictionary in result["cells"]:
		n += int(c["count"])
	return n

func _test_emit_surface() -> void:
	assert_true(_layer("TerrainGrass") >= 0, "the grass material has a weight layer")
	var job := _job(_above_sea(20.0), 0.2, "TerrainGrass")
	var a := GroundCoverEmit.emit(job)
	var b := GroundCoverEmit.emit(job)
	assert_true(_count_of(a) > 1000, "a grassland chunk grows plenty (%d)" % _count_of(a))
	var same := true
	for i in (a["cells"] as Array).size():
		same = same and (a["cells"][i]["buffer"] as PackedFloat32Array) == (b["cells"][i]["buffer"] as PackedFloat32Array)
	assert_true(same and (a["cells"] as Array).size() == (b["cells"] as Array).size(), "the same seed and chunk give identical transforms")
	assert_true(_count_of(GroundCoverEmit.emit(_job(_above_sea(20.0), 0.2, "TerrainGrass", { "seed": 78 }))) > 0
		and str(GroundCoverEmit.emit(_job(_above_sea(20.0), 0.2, "TerrainGrass", { "seed": 78 }))["cells"][0]["buffer"].slice(0, 8)) != str((a["cells"][0]["buffer"] as PackedFloat32Array).slice(0, 8)), "another seed differs")
	var off := 0
	for o: Vector3 in _origins(a):
		if absf(o.y - (_above_sea(20.0) + 0.2 * o.x)) > 0.001:
			off += 1
	assert_eq(off, 0, "every plant stands on the slope of the drawn mesh")

func _test_emit_filters() -> void:
	for m in ["TerrainRock", "TerrainSnow", "TerrainSand"]:
		if _layer(m) >= 0:
			assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, m))), 0, "nothing on %s" % m)
	var table := TerrainWeights.table()
	if int(table["dug"]) >= 0:
		var names := _layer_names()
		assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, str(names[int(table["dug"])])))), 0, "nothing on a fresh dig's soil")
	assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(20.0), 1.8, "TerrainGrass"))), 0, "nothing on a cliff")
	assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(-6.0), 0.0, "TerrainGrass"))), 0, "nothing on the sea floor")
	assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(5000.0), 0.0, "TerrainGrass"))), 0, "nothing above the altitude band")
	assert_eq(_count_of(GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, "TerrainGrass", { "biome": "Desert" }))), 0, "nothing in a biome no kind lists")
	# A placed block: a slab above the middle of the chunk; its footprint carries nothing.
	var job := _job(_above_sea(20.0), 0.0, "TerrainGrass")
	var open := GroundCoverEmit.emit(job)
	var blocked := _with_block(job, Rect2(8.0, 8.0, 6.0, 6.0))
	var covered := GroundCoverEmit.emit(blocked)
	var inside := 0
	for o: Vector3 in _origins(covered):
		if Rect2(8.0, 8.0, 6.0, 6.0).has_point(Vector2(o.x, o.z)):
			inside += 1
	var before := 0
	for o: Vector3 in _origins(open):
		if Rect2(8.0, 8.0, 6.0, 6.0).has_point(Vector2(o.x, o.z)):
			before += 1
	assert_true(before > 50, "the same spot grew cover before the block (%d)" % before)
	assert_eq(inside, 0, "no cover under or on a placed block")
	assert_true(_count_of(covered) > _count_of(open) / 2, "the rest of the chunk keeps its cover")

## `job` with a slab (natural vertices end where the block's begin) above `rect` (chunk-local metres).
func _with_block(job: Dictionary, rect: Rect2) -> Dictionary:
	var v: PackedVector3Array = (job["vertices"] as PackedVector3Array).duplicate()
	var n: PackedVector3Array = (job["normals"] as PackedVector3Array).duplicate()
	var idx: PackedInt32Array = (job["indices"] as PackedInt32Array).duplicate()
	var w0: PackedByteArray = (job["custom0"] as PackedByteArray).duplicate()
	var w1: PackedByteArray = (job["custom1"] as PackedByteArray).duplicate()
	var base := v.size()
	var top := float(v[0].y) + 1.0
	for p in [Vector2(rect.position.x, rect.position.y), Vector2(rect.end.x, rect.position.y), Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.end.y)]:
		v.append(Vector3(p.x, top, p.y))
		n.append(Vector3.UP)
		w0.append_array(PackedByteArray([0, 0, 0, 0]))
		w1.append_array(PackedByteArray([0, 0, 0, 0]))
	idx.append_array(PackedInt32Array([base, base + 2, base + 1, base + 1, base + 2, base + 3]))
	var out := job.duplicate()
	out["vertices"] = v
	out["normals"] = n
	out["indices"] = idx
	out["custom0"] = w0
	out["custom1"] = w1
	return out

func _test_emit_lod_and_share() -> void:
	var full := GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, "TerrainGrass"))
	var coarse := GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, "TerrainGrass", { "full": false }))
	assert_true(not _origins(full, GroundCoverEmit.GROUP_TUFT).is_empty(), "a full-detail chunk grows tufts")
	assert_true(_origins(coarse, GroundCoverEmit.GROUP_TUFT).is_empty(), "a coarse chunk grows no grass")
	assert_true(not _origins(coarse, GroundCoverEmit.GROUP_BUSH).is_empty(), "a coarse chunk still grows bushes")
	var thin := GroundCoverEmit.emit(_job(_above_sea(20.0), 0.0, "TerrainGrass", { "cap": 0.25 }))
	assert_true(_count_of(thin) < _count_of(full) / 2, "a thin cap emits far fewer (%d vs %d)" % [_count_of(thin), _count_of(full)])
	var cell: Dictionary = (full["cells"] as Array)[0]
	var ends: PackedInt32Array = cell["ends"]
	assert_eq(GroundCoverEmit.visible_count(ends, 0.0), 0, "no share, nothing drawn")
	assert_eq(GroundCoverEmit.visible_count(ends, 1.0), int(cell["count"]), "the whole share draws every instance")
	var last := -1
	for k in 21:
		var c := GroundCoverEmit.visible_count(ends, float(k) / 20.0)
		assert_true(c >= last, "the visible count never shrinks as the share grows")
		last = c
	assert_true(GroundCoverEmit.visible_count(ends, 0.3) < GroundCoverEmit.visible_count(ends, 0.9), "a larger share draws more")

# --- the node ---------------------------------------------------------------------------------------------------

const _STUB_SOURCE := "extends Node\nfunc _world_seed() -> int: return 77\nfunc _biome_at(_p) -> String: return \"TemperateGrassland\"\nfunc _chunk_center_xz(_c) -> Vector2: return Vector2.ZERO\n"

func _gc() -> Array:
	var stub := Node.new()
	var sc := GDScript.new()
	sc.source_code = _STUB_SOURCE
	sc.reload()
	stub.set_script(sc)
	var gc := GroundCover.new()
	gc.voxel = stub
	var root := Node3D.new()
	root.set_meta("centre", Vector3(16, 0, 16))
	return [gc, stub, root]

func _free_all(items: Array) -> void:
	for it: Node in items:
		it.free()

func _arrays(job: Dictionary) -> Dictionary:
	return { "vertices": job["vertices"], "normals": job["normals"], "indices": job["indices"], "custom0": job["custom0"],
		"custom1": job["custom1"], "smooth_vertex_count": job["natural"], "local": true, "lod": 1 }

func _test_node_pipeline() -> void:
	var old: Variant = ProjectSettings.get_setting(GroundCover.FADE_SETTING, 48)
	ProjectSettings.set_setting(GroundCover.FADE_SETTING, 48)
	var parts := _gc()
	var gc: Node = parts[0]
	var root: Node3D = parts[2]
	var chunk := Vector2i(0, 0)
	gc.on_surface_built(chunk, _arrays(_job(_above_sea(20.0), 0.0, "TerrainGrass", { "chunk": chunk })), root)
	assert_eq(gc.tracked_chunks(), 1, "the chunk is tracked")
	gc.tick(Vector3(16, 30, 16))
	assert_eq(gc.flush(), 1, "one emit ran")
	gc.tick(Vector3(16, 30, 16))
	var near: int = gc.visible_instances()
	assert_true(near > 500, "cover is drawn when the camera is on the chunk (%d)" % near)
	assert_true(root.get_child_count() == 1 and root.get_child(0).name == "GroundCover", "the cells live under the chunk's root")
	gc.tick(Vector3(16 + 38, 30, 16))
	var mid: int = gc.visible_instances()
	assert_true(mid < near, "fewer plants are drawn as the camera moves away (%d < %d)" % [mid, near])
	gc.tick(Vector3(16 + 400, 30, 16))
	assert_eq(gc.visible_instances(), 0, "nothing is drawn past the fade distance")
	gc.on_chunk_unloaded(chunk)
	assert_eq(gc.tracked_chunks(), 0, "an unloaded chunk is forgotten")
	ProjectSettings.set_setting(GroundCover.FADE_SETTING, old)
	_free_all(parts)

func _test_node_edit() -> void:
	var parts := _gc()
	var gc: Node = parts[0]
	var root: Node3D = parts[2]
	var chunk := Vector2i(0, 0)
	var job := _job(_above_sea(20.0), 0.0, "TerrainGrass", { "chunk": chunk })
	var viewer := Vector3(16, 30, 16)
	gc.on_surface_built(chunk, _arrays(job), root)
	gc.tick(viewer)
	gc.flush()
	gc.tick(viewer)
	var before: int = gc.visible_instances()
	var old_box := root.get_child(0)
	# The edit: the rebuilt chunk announces a mesh with a placed block over a 6 m square.
	var root2 := Node3D.new()
	root2.set_meta("centre", Vector3(16, 0, 16))
	gc.on_surface_built(chunk, _arrays(_with_block(job, Rect2(8.0, 8.0, 6.0, 6.0))), root2)
	assert_eq(old_box.get_parent(), root2, "the cover on show moves to the new root until the new one is ready")
	gc.tick(viewer)
	assert_eq(gc.flush(), 1, "the edited chunk is emitted again")
	gc.tick(viewer)
	var after: int = gc.visible_instances()
	assert_true(after < before and after > before / 2, "the blocked square lost its cover, the rest kept it (%d -> %d)" % [before, after])
	assert_eq(root2.get_child_count(), 1, "one set of cells under the new root")
	root.free()
	gc.on_chunk_unloaded(chunk)
	gc.free()
	parts[1].free()
	root2.free()

func _test_node_off() -> void:
	var lone := Node.new()
	assert_true(GroundCover.attach(lone, null, null) == null, "no voxel slice, no cover")
	lone.free()
	if DisplayServer.get_name() == "headless":
		var holder := Node.new()
		var stub := Node.new()
		assert_true(GroundCover.attach(holder, stub, null) == null, "a headless boot makes no ground cover")
		assert_eq(holder.get_child_count(), 0, "and adds nothing to the tree")
		holder.free()
		stub.free()
	var old: Variant = ProjectSettings.get_setting(GroundCover.FADE_SETTING, 48)
	ProjectSettings.set_setting(GroundCover.FADE_SETTING, 0)
	var parts := _gc()
	var gc: Node = parts[0]
	gc.on_surface_built(Vector2i(0, 0), _arrays(_job(_above_sea(20.0), 0.0, "TerrainGrass", { "chunk": Vector2i(0, 0) })), parts[2])
	gc.tick(Vector3(16, 30, 16))
	assert_eq(gc.flush(), 0, "a zero fade distance starts no work")
	assert_eq(gc.visible_instances(), 0, "and draws nothing")
	ProjectSettings.set_setting(GroundCover.FADE_SETTING, old)
	_free_all(parts)
