extends "res://src/tests/test_support.gd"
## Phase 247 — ground cover placement: deterministic, filtered by material, slope, altitude and detail, thinning with distance.

const GroundCoverRules := preload("res://src/terrain/ground_cover_rules.gd")

func register() -> void:
	_run_test("ground cover: the same seed and tile give the same plants", _test_deterministic)
	_run_test("ground cover: nothing grows on rock, snow, sand, a dig, a placed block or the sea floor", _test_nothing_on)
	_run_test("ground cover: slope, altitude and detail filters hold", _test_filters)
	_run_test("ground cover: density falls with distance and ends at the fade", _test_distance)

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
