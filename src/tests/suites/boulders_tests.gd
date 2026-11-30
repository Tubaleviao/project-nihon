extends "res://src/tests/test_support.gd"
## Phase 303 — rock at hand: the rocky-mountain topsoil rule, the newcomer boulder plan and its placement as
## natural-ground fills, and pick-only rock.

const BouldersRules := preload("res://src/terrain/boulders_rules.gd")
const WorkHost := preload("res://src/core/work_host.gd")

func register() -> void:
	_run_test("boulders: topsoil thins to zero in a biome's rocky band and only there", _test_rocky_topsoil)
	_run_test("boulders: the newcomer plan holds the fabric minimum, is deterministic and never overlaps", _test_newcomer_plan)
	_run_test("boulders: laying a plan fills natural ground with host rock and Ferrite, once", _test_lay)
	_run_test("boulders: bare hands cannot take natural rock, a pick can", _test_pick_only)

func _test_rocky_topsoil() -> void:
	var row := BouldersRules.row("Alpine")
	var above := float(row["rockyAboveMetres"])
	assert_eq(BouldersRules.topsoil_depth("Alpine", above - 1.0, 1.5), 1.5, "below the threshold the biome's own depth stays")
	assert_eq(BouldersRules.topsoil_depth("Alpine", above, 1.5), 0.0, "at the threshold the soil is gone")
	assert_eq(BouldersRules.topsoil_depth("Alpine", above + 900.0, 1.5), 0.0, "and higher up")
	assert_eq(BouldersRules.topsoil_depth("Ocean", 5000.0, 1.5), 1.5, "a biome with no rocky band keeps its soil")
	assert_eq(BouldersRules.topsoil_depth("NoSuchBiome", 5000.0, 1.5), 1.5, "an unknown biome keeps its soil")
	assert_true(BouldersRules.lowest_rocky() <= above, "the cheap gate is the lowest threshold")

func _test_newcomer_plan() -> void:
	var n := BouldersRules.newcomer()
	var centre := Vector2(100.0, -40.0)
	var row := BouldersRules.row("TemperateGrassland")
	var plan := BouldersRules.newcomer_plan(7, "p1", centre, "Ashite", row)
	assert_eq(plan.size(), int(n["minCount"]), "the fabric minimum is laid")
	var ores := 0
	for i in plan.size():
		var b: Dictionary = plan[i]
		assert_true((b["xz"] as Vector2).distance_to(centre) <= float(n["radiusMetres"]), "boulder %d is inside the newcomer radius" % i)
		assert_true(float(b["radius"]) * 2.0 >= float(row["sizeMinMetres"]) - 0.001 and float(b["radius"]) * 2.0 <= float(row["sizeMaxMetres"]) + 0.001, "its size is the biome's")
		if str(b["material"]) == "Ferrite":
			ores += 1
		for j in i:
			assert_true((b["xz"] as Vector2).distance_to(plan[j]["xz"]) > float(b["radius"]) + float(plan[j]["radius"]), "footprints %d and %d do not overlap" % [i, j])
	assert_true(ores >= int(n["minOreCount"]), "at least the fabric's Ferrite share")
	assert_eq(BouldersRules.newcomer_plan(7, "p1", centre, "Ashite", row), plan, "the same seed and player lay the same boulders")
	assert_true(BouldersRules.newcomer_plan(7, "p2", centre, "Ashite", row) != plan, "another player gets another ring")

func _test_lay() -> void:
	var v := _make_voxel()
	var plan: Array = [
		{ "xz": Vector2(10.3, 10.3), "radius": 0.6, "height": 0.8, "material": "Ferrite" },
		{ "xz": Vector2(20.2, 14.1), "radius": 0.3, "height": 0.4, "material": "Ashite" },
	]
	assert_eq(v._edit.lay_boulders(plan), plan.size(), "every boulder changed a column")
	var seen := {}
	for b: Dictionary in plan:
		var tile: Vector2i = v._world_to_tile(b["xz"])
		var runs: Array = v.get_runs_at_tile(tile)
		assert_true(float(runs[-1]["top"]) > 2.0, "the column under a boulder's middle stands above the 2 m ground")
		var spans: Array = v._edit.fill_spans_of(tile)
		assert_true(not spans.is_empty(), "the boulder is a fill edit, natural ground and not a placed block")
		seen[str(spans[0][2])] = true
		assert_eq(str(runs[-1]["material"]), "", "never a placed block")
	assert_true(seen.has("Ferrite") and seen.has("Ashite"), "both host rock and Ferrite are laid")
	var edits_before: int = v._edits.size()
	assert_eq(v._edit.lay_boulders(plan), 0, "laying the same plan again changes nothing")
	assert_eq(v._edits.size(), edits_before, "no edit is added twice")
	v.free()

func _test_pick_only() -> void:
	var v := _make_voxel()
	v._edit.brush_enabled = false
	var inv := InventorySlice.new()
	add_child(inv)
	v.inventory_slice = inv
	assert_true(v._edit.needs_pick(true, "Ferrite", inv), "bare hands on natural ore need a pick")
	assert_true(v._edit.needs_pick(true, "Ashite", inv), "bare hands on natural host rock need a pick")
	assert_true(not v._edit.needs_pick(true, "Soil", inv), "soil needs none")
	assert_true(not v._edit.needs_pick(false, "Ashite", inv), "a placed block keeps its own rules")
	assert_true(not v._edit.needs_pick(true, "Concrete", inv), "built stone is not natural rock")
	inv.add_item("StoneShovel", 1)
	assert_true(v._edit.needs_pick(true, "Ferrite", inv), "a shovel is not a pick")
	inv.add_item("StonePick", 1)
	assert_true(not v._edit.needs_pick(true, "Ferrite", inv), "a pick takes rock and ore")
	# A slab of natural rock: lay a boulder, aim at it.
	var inv2 := InventorySlice.new()
	add_child(inv2)
	v.inventory_slice = inv2
	v._edit.lay_boulders([{ "xz": Vector2(8.25, 8.25), "radius": 0.5, "height": 0.6, "material": "Ferrite" }])
	var tile: Vector2i = v._world_to_tile(Vector2(8.25, 8.25))
	var top: float = float(v.get_runs_at_tile(tile)[-1]["top"])
	var aim := Vector3(8.25, top, 8.25)
	var before: Array = v.get_runs_at_tile(tile)
	var r := v.mine_block(aim, Vector3.UP, "")
	assert_true(not bool(r.get("success", false)), "bare hands on a boulder remove nothing")
	assert_eq(v.get_runs_at_tile(tile), before, "and the ground is as it was")
	inv2.add_item("StonePick", 1)
	r = v.mine_block(aim, Vector3.UP, "")
	assert_true(bool(r.get("success", false)), "a stone pick takes it")
	assert_eq(str(r.get("material", "")), "Ferrite", "and yields Ferrite")
	# The work host starts no hold on rock without a pick.
	var inv3 := InventorySlice.new()
	add_child(inv3)
	v.inventory_slice = inv3
	v._edit.lay_boulders([{ "xz": Vector2(12.25, 12.25), "radius": 0.5, "height": 0.6, "material": "Ferrite" }])
	var wh := WorkHost.new()
	wh.voxel_slice = v
	var t2: Vector2i = v._world_to_tile(Vector2(12.25, 12.25))
	var aim2 := Vector3(12.25, float(v.get_runs_at_tile(t2)[-1]["top"]), 12.25)
	assert_true(wh.resolve("", "block", "", aim2, Vector3.UP, {}).is_empty(), "no hold starts on a boulder with bare hands")
	inv3.add_item("StonePick", 1)
	assert_true(not wh.resolve("", "block", "", aim2, Vector3.UP, {}).is_empty(), "a pick starts the hold")
	inv3.free()
	inv.free()
	inv2.free()
	v.free()
