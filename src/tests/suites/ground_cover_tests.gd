extends "res://src/tests/test_support.gd"
## Phase 247 — ground cover: placement is a pure function of (seed, chunk, tile) and the drawn mesh; nothing grows on
## rock, snow, water, a dig or a placed block, nor outside a kind's slope or altitude band; density falls with distance.

const Rules := preload("res://src/terrain/ground_cover_rules.gd")
const GroundCover := preload("res://src/terrain/ground_cover.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")

const N := 32   # a flat test chunk: 33 x 33 vertices, 1 m apart

func register() -> void:
	_run_test("ground cover: the same seed and tile place the same plants", _test_deterministic)
	_run_test("ground cover: another seed or chunk places other plants", _test_seed_varies)
	_run_test("ground cover: nothing grows on rock, snow, sand, mud or a dig", _test_material_filter)
	_run_test("ground cover: nothing grows under water or above a kind's altitude band", _test_altitude)
	_run_test("ground cover: nothing grows on a slope outside a kind's range", _test_slope)
	_run_test("ground cover: nothing grows on a placed block's triangles", _test_placed_block)
	_run_test("ground cover: grass needs full detail, bushes grow on coarse chunks too", _test_detail)
	_run_test("ground cover: a biome without a density grows nothing", _test_biome)
	_run_test("ground cover: density falls with distance and is gone past the fade", _test_density_distance)
	_run_test("ground cover: a plant stands on the mesh and grass leans with it, bushes stay upright", _test_on_surface)
	_run_test("ground cover: a stored plan counts only when its signature matches, and sway uses a shared material", _test_stored_plan)
	_run_test("ground cover: plan_signature is stable for equal inputs and differs with seed, biome or table", _test_plan_signature)
	_run_test("ground cover: a chunk beyond the fade plans nothing on the main thread (#779)", _test_beyond_fade)
	_run_test("ground cover: a chunk built past the fade is planned when the ring shrinks into range (#841)", _test_cover_when_ring_shrinks)
	_run_test("ground cover: bands fade over a margin and one kind shares one material (#779)", _test_fade_margin_and_material)
	_run_test("ground cover: a tuft is not placed where a dug or edge layer weight passes the filter (#779)", _test_layer_share)
	_run_test("ground cover: the graphics choices come from the table and \"normal\" from the fabric base (#779)", _test_settings_from_table)
	_run_test("ground cover: the node holds one multimesh per kind and band and is absent when off", _test_node)

func _layer(name: String) -> int:
	for l in (TerrainWeights.table()["layers"] as Array):
		if str((l as Dictionary)["name"]) == name:
			return int((l as Dictionary)["layer"])
	return -1

## A flat chunk-local mesh at `y` (metres above sea level), every vertex wearing `layer`; `tilt` slopes it in x.
func _flat(layer: int, alt: float = 10.0, tilt: float = 0.0, lod: int = 1) -> Dictionary:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var w0 := PackedByteArray()
	var w1 := PackedByteArray()
	w0.resize((N + 1) * (N + 1) * 4)
	w1.resize((N + 1) * (N + 1) * 4)
	var nrm := Vector3(-tilt, 1.0, 0.0).normalized()
	for z in N + 1:
		for x in N + 1:
			verts.append(Vector3(x, WorldShape.sea_level() + alt + tilt * x, z))
			normals.append(nrm)
			TerrainWeights.pack({ layer: 1.0 }, w0, w1, z * (N + 1) + x)
	var idx := PackedInt32Array()
	for z in N:
		for x in N:
			var a := z * (N + 1) + x
			idx.append_array([a, a + N + 1, a + 1, a + 1, a + N + 1, a + N + 2])
	return { "vertices": verts, "normals": normals, "indices": idx, "custom0": w0, "custom1": w1,
		"smooth_vertex_count": verts.size(), "local": true, "lod": lod }

func _plan(a: Dictionary, chunk := Vector2i(3, -2), seed_v := 99, biome := "TemperateGrassland") -> Array:
	return Rules.plan(a, chunk, seed_v, biome)

func _kinds(plan: Array) -> Dictionary:
	var c := {}
	for p in plan:
		c[p["kind"]] = int(c.get(p["kind"], 0)) + 1
	return c

func _test_deterministic() -> void:
	var g := _layer("TerrainGrass")
	assert_true(g >= 0, "the grass terrain material has a layer")
	var a := _plan(_flat(g))
	var b := _plan(_flat(g))
	assert_true(a.size() > 50, "a grassland chunk grows plenty (%d)" % a.size())
	assert_eq(a.size(), b.size(), "same count")
	for i in a.size():
		assert_eq(a[i]["pos"], b[i]["pos"], "plant %d is in the same place" % i)
		assert_eq(a[i]["kind"], b[i]["kind"], "and the same kind")

func _test_seed_varies() -> void:
	var g := _layer("TerrainGrass")
	var a := _plan(_flat(g))
	var b := _plan(_flat(g), Vector2i(3, -2), 100)
	var c := _plan(_flat(g), Vector2i(4, -2), 99)
	assert_true(a[0]["pos"] != b[0]["pos"] or a.size() != b.size(), "another seed differs")
	assert_true(a[0]["pos"] != c[0]["pos"] or a.size() != c.size(), "another chunk differs")

func _test_material_filter() -> void:
	for name in ["TerrainRock", "TerrainSnow", "TerrainSand", "TerrainMud", "TerrainDirt"]:
		assert_eq(_plan(_flat(_layer(name))).size(), 0, "nothing grows on %s" % name)
	assert_true(_plan(_flat(_layer("TerrainMoss")), Vector2i(1, 1), 5, "TwilightGrove").size() > 0, "moss grows cover")

func _test_altitude() -> void:
	var g := _layer("TerrainGrass")
	assert_eq(_plan(_flat(g, -3.0)).size(), 0, "nothing under water (below sea level)")
	assert_eq(_plan(_flat(g, 5000.0)).size(), 0, "nothing above every kind's band")
	var kinds: Dictionary = Rules.table()["kinds"]
	var bush_max := float((kinds["Bush"] as Dictionary)["altitudeMax"])
	var grass_max := float((kinds["GrassTuft"] as Dictionary)["altitudeMax"])
	var mid := (minf(bush_max, grass_max) + maxf(bush_max, grass_max)) * 0.5
	var c := _kinds(_plan(_flat(g, mid)))
	var higher := "Bush" if bush_max > grass_max else "GrassTuft"
	var lower := "GrassTuft" if higher == "Bush" else "Bush"
	assert_true(not c.has(lower) and c.has(higher), "between the two ceilings only %s grows (%s)" % [higher, str(c)])

func _test_slope() -> void:
	var g := _layer("TerrainGrass")
	assert_true(_plan(_flat(g, 10.0, 0.2)).size() > 0, "a gentle slope (11 deg) grows")
	assert_eq(_plan(_flat(g, 10.0, 1.2)).size(), 0, "a steep slope (50 deg) grows nothing")

func _test_placed_block() -> void:
	var g := _layer("TerrainGrass")
	var a := _flat(g)
	a["smooth_vertex_count"] = 0
	assert_eq(_plan(a).size(), 0, "with no natural vertices nothing grows")
	var b := _flat(g)
	b["smooth_vertex_count"] = (N + 1) * 16   # the upper half of the chunk is "placed"
	var plants := _plan(b)
	assert_true(plants.size() > 0, "the natural half grows")
	for p in plants:
		assert_true((p["pos"] as Vector3).z < 16.01, "nothing on the placed half (z=%.2f)" % (p["pos"] as Vector3).z)

func _test_detail() -> void:
	var g := _layer("TerrainGrass")
	var coarse := _kinds(_plan(_flat(g, 10.0, 0.0, 2)))
	assert_false(coarse.has("GrassTuft"), "no grass on a coarse chunk")
	assert_true(coarse.has("Bush"), "bushes on a coarse chunk")
	assert_true(_kinds(_plan(_flat(g))).has("GrassTuft"), "grass on a full-detail chunk")

func _test_biome() -> void:
	var g := _layer("TerrainGrass")
	assert_eq(_plan(_flat(g), Vector2i(0, 0), 1, "Desert").size(), 0, "no cover in a desert")
	assert_eq(_plan(_flat(g), Vector2i(0, 0), 1, "NoSuchBiome").size(), 0, "nor in an unknown biome")
	var grass: int = _kinds(_plan(_flat(g), Vector2i(0, 0), 1, "TemperateGrassland")).get("GrassTuft", 0)
	var taiga: int = _kinds(_plan(_flat(g), Vector2i(0, 0), 1, "Taiga")).get("GrassTuft", 0)
	assert_true(grass > taiga, "grassland is denser than taiga (%d vs %d)" % [grass, taiga])

func _test_density_distance() -> void:
	var fade := 60.0
	var fo := 0.5
	assert_eq(Rules.density_at(5.0, fade, fo), 1.0, "full density near")
	assert_true(Rules.density_at(30.0, fade, fo) < 1.0, "less in the middle")
	assert_true(Rules.density_at(55.0, fade, fo) < Rules.density_at(30.0, fade, fo), "least at the edge")
	assert_eq(Rules.density_at(55.0, fade, fo), fo, "the edge keeps the falloff share")
	assert_eq(Rules.density_at(61.0, fade, fo), 0.0, "gone past the fade")
	assert_eq(Rules.density_at(1.0, 0.0, fo), 0.0, "a fade of 0 is off")
	# The bands realise the same curve: a plant's band decides how far out it is drawn.
	assert_eq(Rules.band_range_end(0, fade), fade, "band 0 reaches the fade")
	assert_true(Rules.band_range_end(2, fade) < Rules.band_range_end(1, fade), "outer bands are shorter")
	var kept := [0, 0, 0]
	for i in 1000:
		kept[Rules.band_of(float(i) / 1000.0, fo)] += 1
	assert_true(kept[0] == 500 and kept[1] == 250 and kept[2] == 250, "bands split the ranks by the density steps %s" % str(kept))

func _test_on_surface() -> void:
	var g := _layer("TerrainGrass")
	var plants := _plan(_flat(g, 10.0, 0.3), Vector2i(0, 0), 7)
	var sea := WorldShape.sea_level()
	var saw_grass := false
	var saw_bush := false
	for p in plants:
		var pos: Vector3 = p["pos"]
		assert_true(absf(pos.y - (sea + 10.0 + 0.3 * pos.x)) < 0.001, "plant stands on the mesh")
		if p["kind"] == "GrassTuft":
			saw_grass = true
			assert_true((p["normal"] as Vector3).x < -0.1, "grass leans with the slope")
		else:
			saw_bush = true
			assert_eq(p["normal"], Vector3.UP, "a bush stays upright")
		var t := GroundCover.transform_of(p)
		assert_true(absf(t.basis.get_scale().x - float(p["scale"])) < 0.001, "scaled")
	assert_true(saw_grass and saw_bush, "both kinds placed")

func _test_plan_signature() -> void:
	var t1 := { "tile": 4.0, "kinds": [] }
	var t1_copy := { "tile": 4.0, "kinds": [] }
	var t2 := { "tile": 5.0, "kinds": [] }
	var s := GroundCover.Rules.plan_signature(3, "TemperateGrassland", t1)
	assert_eq(GroundCover.Rules.plan_signature(3, "TemperateGrassland", t1), s, "same instance, same signature (cache hit)")
	assert_eq(GroundCover.Rules.plan_signature(3, "TemperateGrassland", t1_copy), s, "an equal table of another instance gives the same signature")
	assert_true(GroundCover.Rules.plan_signature(3, "TemperateGrassland", t2) != s, "another table, another signature")
	assert_eq(GroundCover.Rules.plan_signature(3, "TemperateGrassland", t1), s, "back to the first table after a miss")
	assert_true(GroundCover.Rules.plan_signature(4, "TemperateGrassland", t1) != s, "another seed, another signature")
	assert_true(GroundCover.Rules.plan_signature(3, "Desert", t1) != s, "another biome, another signature")
	var t3 := { "tile": 4.0, "kinds": [] }
	var s3 := GroundCover.Rules.plan_signature(3, "TemperateGrassland", t3)
	t3["tile"] = 6.0
	assert_true(GroundCover.Rules.plan_signature(3, "TemperateGrassland", t3) != s3, "a table changed in place gives another signature")
	var fab := GroundCover.Rules.table()
	assert_eq(GroundCover.Rules.plan_signature(3, "Desert", fab), [3, "Desert", str(fab).hash()].hash(), "the fabric table's signature is its content hash")
	assert_true(GroundCover.Rules.table() == GroundCover.Rules.table(), "the fabric table is one memoized value")

func _test_node() -> void:
	var g := _layer("TerrainGrass")
	var old: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", null)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 60.0)
	var node := GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland")
	assert_true(node != null, "a node for a grassy chunk")
	if node != null:
		var total := 0
		var longest := 0.0
		for c in node.get_children():
			var inst := c as MultiMeshInstance3D
			total += inst.multimesh.instance_count
			longest = maxf(longest, inst.visibility_range_end)
			assert_true(inst.visibility_range_end > 0.0 and inst.visibility_range_end <= 60.0, "culled by distance")
		assert_eq(total, _plan(_flat(g), Vector2i(0, 0), 3).size(), "every plant is in some band")
		assert_eq(longest, 60.0, "the nearest band reaches the fade distance")
		node.free()
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 0.0)
	assert_true(GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland") == null, "off with a distance of 0")
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old)
	assert_true(GroundCover.ground_cover_for(_flat(_layer("TerrainRock")), Vector2i(0, 0), 3, "TemperateGrassland") == null, "no node on rock")

func _test_stored_plan() -> void:
	var g := _layer("TerrainGrass")
	var old: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", null)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 60.0)
	var t := GroundCover.Rules.table()
	var a := _flat(g)
	a["cover_plan"] = []
	a["cover_sig"] = GroundCover.Rules.plan_signature(3, "TemperateGrassland", t)
	assert_true(GroundCover.ground_cover_for(a, Vector2i(0, 0), 3, "TemperateGrassland") == null, "a matching stored plan is used")
	var b := _flat(g)
	b["cover_plan"] = []
	b["cover_sig"] = GroundCover.Rules.plan_signature(4, "TemperateGrassland", t)
	var node := GroundCover.ground_cover_for(b, Vector2i(0, 0), 3, "TemperateGrassland")
	assert_true(node != null, "a stale stored plan is replanned")
	if node != null:
		node.free()
	assert_true(GroundCover.material("GrassTuft", 0.1) == GroundCover.material("GrassTuft", 0.2), "one material per kind")
	assert_true(GroundCover.material("GrassTuft") != GroundCover.material("Bush"), "another kind, another material")
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old)

## #779 — a chunk past the fade (by ring distance) returns no node and plans nothing, even with no stored plan.
func _test_beyond_fade() -> void:
	var g := _layer("TerrainGrass")
	var old: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", null)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 60.0)
	assert_true(Rules.ring_in_range(0, 60.0) and Rules.ring_in_range(2, 60.0), "the player's chunk and its neighbours are in range")
	assert_false(Rules.ring_in_range(6, 60.0), "six chunks out (160 m) is past a 60 m fade")
	var far := GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland", 6)
	assert_true(far == null, "a far chunk has no cover")
	var plans_before := Rules.plans_made
	GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland", 6)
	assert_eq(Rules.plans_made, plans_before, "and was not planned")
	var near := GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland", 1)
	assert_true(near != null, "a near chunk grows cover")
	assert_true(Rules.plans_made > plans_before, "and was planned")
	if near != null:
		near.free()
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old)

func _test_fade_margin_and_material() -> void:
	var g := _layer("TerrainGrass")
	var old: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", null)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 60.0)
	var node := GroundCover.ground_cover_for(_flat(g), Vector2i(0, 0), 3, "TemperateGrassland")
	assert_true(node != null, "a node")
	if node != null:
		var by_kind := {}
		for c in node.get_children():
			var inst := c as MultiMeshInstance3D
			assert_true(inst.visibility_range_end_margin > 0.0, "a fade margin on the band")
			assert_eq(inst.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "it dithers out")
			var mats: Array = by_kind.get(inst.multimesh.mesh, [])
			mats.append(inst.material_override)
			by_kind[inst.multimesh.mesh] = mats
		for mesh in by_kind:
			var mats: Array = by_kind[mesh]
			for m in mats:
				assert_true(m == mats[0], "every band of one kind shares one material")
		node.free()
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old)

## #779 — the filter reads every layer's weight at the tuft: grass 0.5 / dug 0.5 at each corner is dominated by neither, yet fails.
func _test_layer_share() -> void:
	var grass := _layer("TerrainGrass")
	var dug := -1
	for l in (TerrainWeights.table()["layers"] as Array):
		if str((l as Dictionary)["name"]) == "TerrainRock":
			dug = int((l as Dictionary)["layer"])
	var w0 := PackedByteArray()
	var w1 := PackedByteArray()
	w0.resize(3 * 4)
	w1.resize(3 * 4)
	var layers := { grass: true }
	TerrainWeights.pack({ grass: 1.0 }, w0, w1, 0)
	TerrainWeights.pack({ grass: 1.0 }, w0, w1, 1)
	TerrainWeights.pack({ dug: 1.0 }, w0, w1, 2)
	var corners := [0, 1, 2]
	assert_true(Rules.layer_share(w0, w1, corners, Vector3(0.5, 0.5, 0.0), layers) > 0.99, "on the grass edge of the triangle the share is whole")
	assert_true(Rules.layer_share(w0, w1, corners, Vector3(0.1, 0.1, 0.8), layers) < Rules.MIN_LAYER_SHARE, "near the rock corner the grass share is under the filter")
	assert_true(Rules.layer_share(w0, w1, corners, Vector3(0.4, 0.4, 0.2), layers) >= Rules.MIN_LAYER_SHARE, "a little rock in the blend still grows")

func _test_settings_from_table() -> void:
	var GameSettingsScript := preload("res://src/core/game_settings.gd")
	assert_eq(GameSettingsScript.SPEC["ground_cover"]["values"], GameSettingsScript.GROUND_COVER.keys(), "the choices are the table's keys, in order")
	assert_eq(GameSettingsScript.ground_cover_metres("normal"), Rules.fade_base(), "normal is the fabric base")
	assert_eq(GameSettingsScript.ground_cover_metres("off"), 0.0, "off is zero")
	assert_eq(GameSettingsScript.ground_cover_metres("nonsense"), Rules.fade_base(), "an unknown choice falls back to the fabric base")

## #841 - a chunk attached past the fade carries no cover; once the window moves it into range it is queued for a rebuild.
func _test_cover_when_ring_shrinks() -> void:
	var old: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", null)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", 60.0)
	var cm := preload("res://src/terrain/chunk_manager.gd").new()
	cm._last_centers = [Vector2i(0, 0)]
	cm._loaded["6,0"] = true
	cm._cover.pending["6,0"] = Vector2i(6, 0)
	cm._cover.pending["7,0"] = Vector2i(7, 0)   # not loaded any more: dropped
	assert_eq(cm._cover.ready(cm._loaded, cm._near).size(), 0, "six chunks out stays pending")
	assert_false(cm._cover.pending.has("7,0"), "a chunk no longer loaded is dropped")
	cm._last_centers = [Vector2i(5, 0)]
	var ready: Array = cm._cover.ready(cm._loaded, cm._near)
	assert_eq(ready, [Vector2i(6, 0)], "one chunk out is in range and ready for its cover plan")
	assert_true(cm._cover.pending.is_empty(), "and no longer pending")
	cm.free()
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old)
