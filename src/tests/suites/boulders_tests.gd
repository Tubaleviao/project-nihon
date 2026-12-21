extends "res://src/tests/test_support.gd"
## Phase 303 — rock at hand: the rocky-mountain topsoil rule, the newcomer boulder plan and its placement as
## natural-ground fills, and pick-only rock.

const RegionStore := preload("res://src/persistence/region_store.gd")
const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const BouldersRules := preload("res://src/terrain/boulders_rules.gd")
const WorkHost := preload("res://src/core/work_host.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

func register() -> void:
	_run_test("boulders: topsoil thins to zero in a biome's rocky band and only there", _test_rocky_topsoil)
	_run_test("boulders: the newcomer plan holds the fabric minimum, is deterministic and never overlaps", _test_newcomer_plan)
	_run_test("boulders: laying a plan fills natural ground with host rock and Ferrite, once", _test_lay)
	_run_test("boulders: a chunk's plan follows the biome density and keeps off the edge", _test_chunk_plan)
	_run_test("boulders: a freshly recorded chunk is laid once and a pre-boulder chunk never", _test_chunk_record_flag)
	_run_test("boulders: a streamed chunk's contents spawn lays its boulders first", _test_streamed_chunk_lays)
	_run_test("boulders: bare hands cannot take natural rock, a pick can", _test_pick_only)
	_run_test("boulders: a chunk recorded before the thinning keeps its topsoil", _test_old_chunk_keeps_topsoil)
	_run_test("boulders: the GDScript topsoil thins by the run's own top like the native path", _test_topsoil_uses_run_top)
	_run_test("boulders: a dug wall in an old chunk keeps its soil, as its mining does", _test_dug_old_chunk_keeps_soil)
	_run_test("boulders: the laid mark waits for the boulder edits to be saved", _test_laid_mark_waits_for_save)
	_run_test("boulders: laying a chunk again after a crash before its mark changes nothing", _test_relay_after_crash_is_noop)
	_run_test("boulders: thins_at memoises its record lookup per chunk", _test_thins_memo)
	_run_test("boulders: ferrite boulders fall in the fabric ore size range, bigger than stone (Phase 360)", _test_kind_sizes)
	_run_test("boulders: stone boulders come at their biome share, laid with the host stone (Phase 360)", _test_stone_share)
	_run_test("boulders: stone and ferrite fills draw with their own terrain layers (Phase 360)", _test_kind_layers)
	_run_test("boulders: a blocky ferrite profile is not a round stone dome (Phase 360)", _test_kind_shapes)
	_run_test("boulders: the same seed lays the same boulders on two builds (Phase 360)", _test_same_seed_two_builds)
	_run_test("boulders: mining a stone boulder gives stone, a ferrite one ferrite (Phase 360)", _test_kind_yields)
	_run_test("boulders: a pick mines a boulder at its top, edge and base, a shovel needs a pick (Phase 368)", _test_pick_mines_boulder)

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
		var k := BouldersRules.kind(str(b["kind"]))
		assert_true(float(b["radius"]) * 2.0 >= float(k["sizeMinMetres"]) - 0.001 and float(b["radius"]) * 2.0 <= float(k["sizeMaxMetres"]) + 0.001, "its size is its kind's")
		assert_true((b["xz"] as Vector2).distance_to(centre) + BouldersRules.reach(b) <= float(n["radiusMetres"]) + 0.001, "boulder %d's footprint stays in the ring" % i)
		if str(b["material"]) == "Ferrite":
			ores += 1
		for j in i:
			assert_true((b["xz"] as Vector2).distance_to(plan[j]["xz"]) > BouldersRules.reach(b) + BouldersRules.reach(plan[j]), "footprints %d and %d do not overlap" % [i, j])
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
	var hand := _rig_hand(inv)   # Phase 309: the tool in hand, not in the pack
	assert_true(v._edit.needs_pick(true, "Ferrite", inv), "bare hands on natural ore need a pick")
	assert_true(v._edit.needs_pick(true, "Ashite", inv), "bare hands on natural host rock need a pick")
	assert_true(not v._edit.needs_pick(true, "Soil", inv), "soil needs none")
	assert_true(not v._edit.needs_pick(false, "Ashite", inv), "a placed block keeps its own rules")
	assert_true(not v._edit.needs_pick(true, "Concrete", inv), "built stone is not natural rock")
	inv.add_item("StoneShovel", 1)
	hand["item"] = "StoneShovel"
	assert_true(v._edit.needs_pick(true, "Ferrite", inv), "a shovel is not a pick")
	inv.add_item("StonePick", 1)
	hand["item"] = "StonePick"
	assert_true(not v._edit.needs_pick(true, "Ferrite", inv), "a pick takes rock and ore")
	# A slab of natural rock: lay a boulder, aim at it.
	var inv2 := InventorySlice.new()
	add_child(inv2)
	v.inventory_slice = inv2
	var hand2 := _rig_hand(inv2)
	v._edit.lay_boulders([{ "xz": Vector2(8.25, 8.25), "radius": 0.5, "height": 0.6, "material": "Ferrite" }])
	var tile: Vector2i = v._world_to_tile(Vector2(8.25, 8.25))
	var top: float = float(v.get_runs_at_tile(tile)[-1]["top"])
	var aim := Vector3(8.25, top, 8.25)
	var before: Array = v.get_runs_at_tile(tile)
	var r := v.mine_block(aim, Vector3.UP, "")
	assert_true(not bool(r.get("success", false)), "bare hands on a boulder remove nothing")
	assert_eq(v.get_runs_at_tile(tile), before, "and the ground is as it was")
	inv2.add_item("StonePick", 1)
	hand2["item"] = "StonePick"
	r = v.mine_block(aim, Vector3.UP, "")
	assert_true(bool(r.get("success", false)), "a stone pick takes it")
	assert_eq(str(r.get("material", "")), "Ferrite", "and yields Ferrite")
	# The work host starts no hold on rock without a pick.
	var inv3 := InventorySlice.new()
	add_child(inv3)
	v.inventory_slice = inv3
	var hand3 := _rig_hand(inv3)
	v._edit.lay_boulders([{ "xz": Vector2(12.25, 12.25), "radius": 0.5, "height": 0.6, "material": "Ferrite" }])
	var wh := WorkHost.new()
	wh.voxel_slice = v
	var t2: Vector2i = v._world_to_tile(Vector2(12.25, 12.25))
	var aim2 := Vector3(12.25, float(v.get_runs_at_tile(t2)[-1]["top"]), 12.25)
	assert_true(wh.resolve("", "block", "", aim2, Vector3.UP, {}).is_empty(), "no hold starts on a boulder with bare hands")
	inv3.add_item("StonePick", 1)
	hand3["item"] = "StonePick"
	assert_true(not wh.resolve("", "block", "", aim2, Vector3.UP, {}).is_empty(), "a pick starts the hold")
	inv3.free()
	inv.free()
	inv2.free()
	v.free()

func _test_chunk_plan() -> void:
	var row := BouldersRules.row("Alpine")
	var a := BouldersRules.chunk_plan(5, Vector2i(2, -3), Vector2(64.0, -96.0), 32.0, "Ashite", row)
	assert_eq(BouldersRules.chunk_plan(5, Vector2i(2, -3), Vector2(64.0, -96.0), 32.0, "Ashite", row), a, "the same chunk lays the same boulders")
	var total := 0
	for cx in 40:
		var plan := BouldersRules.chunk_plan(5, Vector2i(cx, 0), Vector2(cx * 32.0, 0.0), 32.0, "Ashite", row)
		total += plan.size()
		for b in plan:
			var xz: Vector2 = b["xz"]
			var m := BouldersRules.reach(b)
			assert_true(xz.x - cx * 32.0 >= m and xz.x - cx * 32.0 <= 32.0 - m and xz.y >= m and xz.y <= 32.0 - m, "a boulder keeps off the chunk's edge")
	var expect := float(row["density"]) * 32.0 * 32.0 / 10000.0 * 40.0
	assert_true(absf(float(total) - expect) < expect * 0.5, "the count follows the biome density (%d vs %.1f)" % [total, expect])
	assert_eq(BouldersRules.chunk_plan(5, Vector2i(0, 0), Vector2.ZERO, 32.0, "Ashite", BouldersRules.row("Ocean")), [], "an ocean chunk has none")

func _test_chunk_record_flag() -> void:
	var rec := RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0], "o": 0 })
	assert_eq(int(rec.get("o", -1)), 0, "a due chunk keeps o = 0")
	rec = RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0], "o": 7 })
	assert_true(not rec.has("o"), "a bad flag is dropped alone")
	rec = RegionStore.normalize_gen({ "v": 12, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0] })
	assert_true(not rec.has("o"), "a chunk recorded before boulders has no flag and is never laid")
	# lay_chunk_boulders: a recorded chunk with o = 0 is laid once, then written back with o = 1.
	var v := _make_voxel()
	var written: Array = []
	v._edit.record_writer = func(c: Vector2i, r: Dictionary) -> void: written.append([c, r])
	var terrain := TerrainSlice.new()
	add_child(terrain)
	terrain.set_world_seed(11)
	v.terrain_slice = terrain
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "VolcanicBadlands", "h": [2.0, 2.0, 2.0, 2.0], "o": 0 }))
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	assert_true(not v._edits.is_empty(), "the dense biome laid boulders as edits")
	v._dirty_chunks.clear()
	v._inflight_chunks.clear()   # the save has landed
	v._edit.release_laid_marks()
	assert_eq(written.size(), 1, "the record is written back once")
	assert_eq(int(written[0][1]["o"]), 1, "with o = 1")
	ChunkRecords.set_record(Vector2i(0, 0), written[0][1])
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	assert_eq(written.size(), 1, "a laid chunk is not laid again")
	ChunkRecords.clear()
	terrain.free()
	v.free()


class LaySpy extends Node:
	var laid: Array = []
	var _edit: Node = self
	func lay_chunk_boulders(c: Vector2i) -> void:
		laid.append(c)

## The production path (ChunkManager streaming a chunk in) reaches `lay_chunk_boulders`; `chunk_ready` never fires there.
func _test_streamed_chunk_lays() -> void:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var real: Node = cm.voxel_slice
	var spy := LaySpy.new()
	add_child(spy)
	cm.voxel_slice = spy
	cm.load_chunk(Vector2i(0, 0))
	_wait_for_builds(cm)
	assert_eq(spy.laid.size(), 1, "a built chunk's contents spawn lays its boulders once")
	cm.voxel_slice = real
	rig["cm"].free()
	rig["voxel"].free()
	rig["terrain"].free()
	rig["player"].free()
	spy.free()

## #774: a chunk recorded before worldgen 19 keeps its soil; unrecorded land and v >= 19 thin.
func _test_old_chunk_keeps_topsoil() -> void:
	var above := float(BouldersRules.row("Alpine")["rockyAboveMetres"])
	var xz := Vector2(1.0, 1.0)   # chunk (0, 0)
	var rec := { "v": 18, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0] }
	assert_true(BouldersRules.thins_at(xz), "unrecorded land thins")
	assert_eq(BouldersRules.topsoil_depth_at("Alpine", above + 10.0, 1.5, xz), 0.0, "unrecorded rocky ground has no soil")
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen(rec))
	assert_true(not BouldersRules.thins_at(xz), "a v18 chunk does not thin")
	assert_eq(BouldersRules.topsoil_depth_at("Alpine", above + 10.0, 1.5, xz), 1.5, "a v18 chunk keeps its soil in the band")
	var runs := { "0,0": [{ "top": above + 10.0, "soil_depth": 1.5 }] }
	BouldersRules.thin_runs(runs, func(_p: Vector2) -> String: return "Alpine")
	assert_eq(float(runs["0,0"][0]["soil_depth"]), 1.5, "the native-path pass leaves a v18 chunk alone")
	rec["v"] = TerrainSlice.WORLDGEN_VERSION
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen(rec))
	assert_true(BouldersRules.thins_at(xz), "a current chunk thins")
	BouldersRules.thin_runs(runs, func(_p: Vector2) -> String: return "Alpine")
	assert_eq(float(runs["0,0"][0]["soil_depth"]), 0.0, "and the native-path pass thins it")
	ChunkRecords.clear()

## #774: `apply_dug` paints the walls of a dug rocky-band tile with the same topsoil rule as the mining yield.
func _test_dug_old_chunk_keeps_soil() -> void:
	var t := TerrainWeights.table()
	var dug := int(t["dug"])
	var n := VoxelConsts.CHUNK_SIZE
	var above := float(BouldersRules.row("Alpine")["rockyAboveMetres"])
	var td := float(BouldersRules.row("Alpine").get("topsoilDepth", 1.0))
	var top := above + 10.0
	var heightmap: Array = []
	heightmap.resize(n * n)
	heightmap.fill(top)
	var biomes := {}
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			biomes[TerrainWeights._key(Vector2i(dx, dz))] = "Alpine"
	var verts := PackedVector3Array([Vector3(5.5 * VoxelConsts.TILE_SIZE, top - td * 0.5, 5.5 * VoxelConsts.TILE_SIZE)])
	var edits := { "5,5": [{ "op": "remove", "bottom": top - td - 1.0, "top": top }] }
	var soil_weight := func(rec: Dictionary) -> float:
		if not rec.is_empty():
			ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen(rec))
		var built := { "vertices": verts, "custom0": PackedByteArray(), "custom1": PackedByteArray(), "smooth_vertex_count": 1 }
		built["custom0"].resize(4)
		built["custom1"].resize(4)
		TerrainWeights.pack({ TerrainWeights.biome_layer(t, "Alpine"): 1.0 }, built["custom0"], built["custom1"], 0)
		TerrainWeights.apply_dug(built, Vector2i.ZERO, heightmap, { "edits": edits, "biomes": biomes })
		ChunkRecords.clear()
		return float(TerrainWeights.unpack(built["custom0"], built["custom1"], 0).get(dug, 0.0))
	assert_true(soil_weight.call({}) < 0.01, "unrecorded rocky ground digs to rock, not soil")
	var old := { "v": 18, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0], "o": 0 }
	assert_true(soil_weight.call(old) > 0.5, "a v18 chunk's dug wall keeps its soil under the topsoil depth")
	var current := { "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0], "o": 0 }
	assert_true(soil_weight.call(current) < 0.01, "a current chunk's dug wall is rock in the band")

## #774: `_apply_topsoil` judges the run's own top, as `thin_runs` does, not the column's natural surface.
func _test_topsoil_uses_run_top() -> void:
	ChunkRecords.clear()
	var boulder_biomes: Dictionary = (GameData.WORLD_SYSTEMS["Boulders"] as Resource).get("biomes")
	var biome := ""
	for k in boulder_biomes:
		if boulder_biomes[k].get("rockyAboveMetres") != null and not VoxelSlice.surface_style(str(k)).is_empty():
			biome = str(k)
			break
	assert_true(biome != "", "some biome has both a rocky band and a soil style")
	var above := float(BouldersRules.row(biome)["rockyAboveMetres"])
	var entry := { "material": "", "top": above + 0.01, "bottom": 0.0 }
	VoxelSlice._apply_topsoil(entry, Vector2(1.0, 1.0), { "0,0": biome }, above - 0.01, VoxelSlice._field(0, {}), {})
	assert_true(entry.has("soil_depth"), "the run got a soil line")
	assert_eq(float(entry["soil_depth"]), 0.0, "the run's top is in the band although the column surface is just under it")

## #774: the `o` = 1 mark is written only once the boulders' chunks are neither dirty nor being saved; a chunk that lays nothing is marked at once.
func _test_laid_mark_waits_for_save() -> void:
	var v := _make_voxel()
	var written: Array = []
	v._edit.record_writer = func(c: Vector2i, r: Dictionary) -> void: written.append([c, r])
	var terrain := TerrainSlice.new()
	add_child(terrain)
	terrain.set_world_seed(11)
	v.terrain_slice = terrain
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "VolcanicBadlands", "h": [2.0, 2.0, 2.0, 2.0], "o": 0 }))
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	assert_true(not v._edits.is_empty(), "boulders were laid")
	assert_eq(written.size(), 0, "no mark yet: the edits are not saved")
	var edits_before: int = v._edits.size()
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	assert_eq(v._edits.size(), edits_before, "a chunk laid this session is not laid again while its mark waits")
	v._edit.release_laid_marks()
	assert_eq(written.size(), 0, "still dirty: still waiting")
	v._dirty_chunks.clear()
	v._inflight_chunks["0,0"] = true
	v._edit.release_laid_marks()
	assert_eq(written.size(), 0, "being written: still waiting")
	v._inflight_chunks.clear()
	v._edit.release_laid_marks()
	assert_eq(written.size(), 1, "saved: the mark is written")
	assert_eq(int(written[0][1]["o"]), 1, "with o = 1")
	v._edit.release_laid_marks()
	assert_eq(written.size(), 1, "and only once")
	# A chunk whose plan lays nothing (an ocean) is marked at once.
	ChunkRecords.set_record(Vector2i(1, 0), RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "Ocean", "h": [-5.0, -5.0, -5.0, -5.0], "o": 0 }))
	v._edit.lay_chunk_boulders(Vector2i(1, 0))
	assert_eq(written.size(), 2, "nothing laid, nothing to lose: marked at once")
	# A world reset forgets marks still waiting, so they never stamp the new world's records.
	v._edit._laid_pending["0,0"] = { "canon": Vector2i(0, 0), "keys": ["0,0"] }
	assert_true(not v._edit._laid_pending.is_empty(), "a mark is waiting")
	v.reset_world()
	assert_true(v._edit._laid_pending.is_empty(), "a world reset drops waiting marks")
	ChunkRecords.clear()
	terrain.free()
	v.free()

## #808: the edits were saved but the `o` mark never written (a crash): the next load lays the chunk again, and nothing changes.
func _test_relay_after_crash_is_noop() -> void:
	var v := _make_voxel()
	var written: Array = []
	v._edit.record_writer = func(c: Vector2i, r: Dictionary) -> void: written.append([c, r])
	var terrain := TerrainSlice.new()
	add_child(terrain)
	terrain.set_world_seed(11)
	v.terrain_slice = terrain
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "VolcanicBadlands", "h": [2.0, 2.0, 2.0, 2.0], "o": 0 }))
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	assert_true(not v._edits.is_empty(), "boulders were laid")
	var ops_before := 0
	for k in v._edits:
		ops_before += (v._edits[k] as Array).size()
	# the crash: edits saved, mark lost, session over (pending list gone), record still o = 0
	v._edit._laid_pending.clear()
	v._dirty_chunks.clear()
	v._inflight_chunks.clear()
	written.clear()
	v._edit.lay_chunk_boulders(Vector2i(0, 0))
	var ops_after := 0
	for k in v._edits:
		ops_after += (v._edits[k] as Array).size()
	assert_eq(ops_after, ops_before, "a second lay adds no edit")
	ChunkRecords.clear()
	terrain.free()
	v.free()

func _test_thins_memo() -> void:
	var xz := Vector2(1.0, 1.0)   # chunk (0, 0)
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen({ "v": 18, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0] }))
	var memo := {}
	assert_true(not BouldersRules.thins_at(xz, memo), "a v18 chunk does not thin")
	assert_eq(memo.size(), 1, "the answer is memoised per chunk")
	ChunkRecords.set_record(Vector2i(0, 0), RegionStore.normalize_gen({ "v": TerrainSlice.WORLDGEN_VERSION, "f": 1, "b": "Alpine", "h": [1.0, 1.0, 1.0, 1.0] }))
	assert_true(not BouldersRules.thins_at(xz, memo), "the memo answers without a lookup")
	assert_true(BouldersRules.thins_at(xz), "no memo: the live record answers")
	ChunkRecords.clear()

## Many chunks of one biome's scatter (Phase 360 tests).
func _scatter(biome: String, chunks: int) -> Array:
	var out: Array = []
	for cx in chunks:
		out.append_array(BouldersRules.chunk_plan(11, Vector2i(cx, 3), Vector2(cx * 32.0, 96.0), 32.0, "Ashite", BouldersRules.row(biome)))
	return out

func _test_kind_sizes() -> void:
	var ore := BouldersRules.kind("ore")
	var stone := BouldersRules.kind("stone")
	assert_true(float(ore["sizeMaxMetres"]) > float(stone["sizeMaxMetres"]) and float(ore["sizeMinMetres"]) > float(stone["sizeMinMetres"]),
		"the fabric gives Ferrite boulders a larger size range than stone")
	var ores := 0
	for b: Dictionary in _scatter("Alpine", 60):
		var k := BouldersRules.kind(str(b["kind"]))
		var size := float(b["radius"]) * 2.0
		assert_true(size >= float(k["sizeMinMetres"]) - 0.001 and size <= float(k["sizeMaxMetres"]) + 0.001, "a %s boulder's size %.2f is in its fabric range" % [b["kind"], size])
		assert_true(absf(float(b["height"]) - size * float(k["heightRatio"])) < 0.001, "its height follows the kind's ratio")
		if str(b["kind"]) == "ore":
			ores += 1
			assert_eq(str(b["material"]), "Ferrite", "an ore boulder is Ferrite")
			assert_eq(str(b["shape"]), str(ore["shape"]), "with the ore kind's shape")
	assert_true(ores > 0, "the scatter laid some Ferrite boulders")

func _test_stone_share() -> void:
	var row := BouldersRules.row("Alpine")
	assert_true(absf(float(row["oreShare"]) + float(row["stoneShare"]) - 1.0) < 0.001, "the fabric shares sum to 1")
	var plan := _scatter("Alpine", 120)
	var stones := 0
	for b: Dictionary in plan:
		if str(b["kind"]) == "stone":
			stones += 1
			assert_eq(str(b["material"]), "Ashite", "a stone boulder is the biome's host stone")
			assert_eq(str(b["shape"]), str(BouldersRules.kind("stone")["shape"]), "with the stone kind's shape")
	var share := float(stones) / float(maxi(1, plan.size()))
	assert_true(plan.size() > 100, "enough boulders to judge the share (%d)" % plan.size())
	assert_true(absf(share - float(row["stoneShare"])) < 0.08, "stone boulders come at the biome's stoneShare (%.2f vs %.2f)" % [share, float(row["stoneShare"])])
	assert_eq(BouldersRules.stone_material("TemperateForest"), "Ashite", "a temperate stone boulder is Ashite, not the Ferrite a deep dig yields")
	assert_eq(BouldersRules.stone_material("TwilightGrove"), str(BouldersRules.row("TwilightGrove")["host"]), "each biome's stone is its fabric host")
	var n := BouldersRules.newcomer()
	var ring := BouldersRules.newcomer_plan(7, "p9", Vector2.ZERO, BouldersRules.stone_material("TemperateGrassland"), BouldersRules.row("TemperateGrassland"))
	var ring_ores := 0
	for b: Dictionary in ring:
		if str(b["material"]) == "Ferrite":
			ring_ores += 1
		else:
			assert_eq(str(b["material"]), "Ashite", "the newcomer ring's other boulders are plain stone")
	assert_eq(ring.size(), int(n["minCount"]), "the newcomer minimum still holds")
	assert_true(ring_ores >= int(n["minOreCount"]), "with at least the fabric's Ferrite near the spawn")
	var v := _make_voxel()
	var b0: Dictionary = BouldersRules.chunk_plan(11, Vector2i(0, 0), Vector2.ZERO, 32.0, "Ashite", { "density": 30.0, "oreShare": 0.0, "stoneShare": 1.0 })[0]
	v._edit.lay_boulders([b0])
	var spans: Array = v._edit.fill_spans_of(v._world_to_tile(b0["xz"]))
	assert_true(not spans.is_empty() and str(spans[0][2]) == "Ashite", "a laid stone boulder is a fill of the stone material")
	v.free()

func _test_kind_layers() -> void:
	var t := TerrainWeights.table()
	var rock := -1
	var ferrite := -1
	for l in t["layers"]:
		if str(l["name"]) == "TerrainRock": rock = int(l["layer"])
		if str(l["name"]) == "TerrainOre": ferrite = int(l["layer"])
	assert_true(rock >= 0 and ferrite >= 0 and rock != ferrite, "rock and Ferrite are two terrain layers")
	assert_eq(TerrainWeights.fill_layer(t, "Ashite", -1), rock, "a stone boulder draws as plain grey rock")
	assert_eq(TerrainWeights.fill_layer(t, "Lumenfite", -1), rock, "so does a Lumenfite one")
	assert_eq(TerrainWeights.fill_layer(t, "Ferrite", -1), ferrite, "a Ferrite boulder draws with its ore layer")
	assert_eq(TerrainWeights.fill_layer(t, "Sand", -1), TerrainWeights.material_layer(t, "Sand", -1), "a material no terrain material fills keeps its Terrain<material> lookup")
	assert_eq(TerrainWeights.host_layer(t, "TemperateForest", rock), rock, "dug Ferrite host rock still shows the rock layer, not the boulder's")
	var edits := { "3,4": [{ "op": "add", "bottom": 2.0, "top": 2.5, "material": "", "fill": "Ferrite" }],
		"5,4": [{ "op": "add", "bottom": 2.0, "top": 2.5, "material": "", "fill": "Ashite" }] }
	var spans := TerrainWeights.fill_spans(edits, t)
	assert_eq(int(spans["3,4"][0][2]), ferrite, "a Ferrite fill span is on the Ferrite layer")
	assert_eq(int(spans["5,4"][0][2]), rock, "a stone fill span is on the rock layer, not the dug soil")

func _test_kind_shapes() -> void:
	var round := { "radius": 1.0, "height": 1.6, "shape": "round", "jag": 0, "seed": 0 }
	var blocky := { "radius": 1.0, "height": 1.6, "shape": "blocky", "jag": 1, "seed": 0 }
	var step := VoxelConsts.STEP_HEIGHT
	var at := Vector2(0.7, 0.0)
	assert_true(BouldersRules.profile_steps(blocky, at, Vector2i(1, 0), false, step) > BouldersRules.profile_steps(round, at, Vector2i(1, 0), false, step) + 1,
		"at 0.7 of the radius a blocky top still stands near full height, a dome has fallen")
	assert_eq(BouldersRules.profile_steps(round, Vector2(0.75, 0.75), Vector2i(1, 1), false, step), 0, "a round boulder leaves the diagonal corner bare")
	assert_true(BouldersRules.profile_steps(blocky, Vector2(0.75, 0.75), Vector2i(1, 1), false, step) > 0, "a blocky one fills it")
	assert_true(BouldersRules.reach(blocky) > BouldersRules.reach(round), "so its footprint reaches further")
	for sd in [0, 45, 77, 200]:
		var turned := blocky.duplicate()
		turned["seed"] = sd
		for i in 32:
			var at_edge := Vector2.from_angle(TAU * i / 32.0) * BouldersRules.reach(turned) * 1.01
			assert_eq(BouldersRules.profile_steps(turned, at_edge, Vector2i(i, 0), false, step), 0, "a blocky footprint stays inside its reach (seed %d, ray %d)" % [sd, i])
	assert_true(BouldersRules.profile_steps(round, Vector2(5.0, 0.0), Vector2i(9, 0), true, step) > 0 and BouldersRules.profile_steps(blocky, Vector2(5.0, 0.0), Vector2i(9, 0), true, step) > 0,
		"the middle tile always holds rock")
	var tops := {}
	for i in 12:
		tops[BouldersRules.profile_steps(blocky, Vector2(0.1, 0.0), Vector2i(i, 0), false, step)] = true
	assert_true(tops.size() > 1, "a blocky top is jagged tile to tile")
	assert_eq(BouldersRules.profile_steps(blocky, Vector2(0.1, 0.0), Vector2i(4, 0), false, step), BouldersRules.profile_steps(blocky, Vector2(0.1, 0.0), Vector2i(4, 0), false, step), "and the jag is seeded")
	assert_true(str(BouldersRules.kind("ore")["shape"]) != str(BouldersRules.kind("stone")["shape"]), "the fabric gives the two kinds different shapes")

func _test_same_seed_two_builds() -> void:
	var a := _make_voxel()
	var b := _make_voxel()
	var row := BouldersRules.row("Alpine")
	var pa := BouldersRules.chunk_plan(21, Vector2i(0, 0), Vector2.ZERO, 32.0, "Ashite", row)
	var pb := BouldersRules.chunk_plan(21, Vector2i(0, 0), Vector2.ZERO, 32.0, "Ashite", row)
	assert_eq(pa, pb, "the same seed plans the same boulders")
	assert_true(not pa.is_empty(), "the chunk has boulders")
	assert_true(a._edit.lay_boulders(pa) > 0, "they are laid")
	b._edit.lay_boulders(pb)
	assert_eq(a._edits, b._edits, "and the two builds lay the same edits, shape and jag included")
	a.free()
	b.free()

func _test_kind_yields() -> void:
	var v := _make_voxel()
	v._edit.brush_enabled = false
	var inv := InventorySlice.new()
	add_child(inv)
	v.inventory_slice = inv
	var hand := _rig_hand(inv)
	inv.add_item("StonePick", 1)
	hand["item"] = "StonePick"
	var plan := [
		{ "xz": Vector2(8.25, 8.25), "radius": 0.5, "height": 0.6, "kind": "stone", "material": "Ashite", "shape": "round", "jag": 0, "seed": 1 },
		{ "xz": Vector2(14.25, 8.25), "radius": 0.8, "height": 1.0, "kind": "ore", "material": "Ferrite", "shape": "blocky", "jag": 1, "seed": 2 },
	]
	assert_eq(v._edit.lay_boulders(plan), 2, "both boulders are laid")
	for b: Dictionary in plan:
		var tile: Vector2i = v._world_to_tile(b["xz"])
		var aim := Vector3((b["xz"] as Vector2).x, float(v.get_runs_at_tile(tile)[-1]["top"]), (b["xz"] as Vector2).y)
		var r := v.mine_block(aim, Vector3.UP, "")
		assert_true(bool(r.get("success", false)), "a pick takes the %s boulder" % b["kind"])
		assert_eq(str(r.get("material", "")), str(b["material"]), "and it yields %s" % b["material"])
	inv.free()
	v.free()

## Phase 368 — every aim point on a laid boulder (the dome top, an edge drawn over the soil beside it, the base) asks
## for a pick and yields the boulder's fill; the soil one tile outside still asks for a shovel.
func _test_pick_mines_boulder() -> void:
	for brush in [false, true]:
		var v := _make_voxel()
		v._edit.brush_enabled = brush
		v._edit.shovel_only = true
		var inv := InventorySlice.new()
		add_child(inv)
		v.inventory_slice = inv
		var hand := _rig_hand(inv)
		inv.add_item("StonePick", 1)
		inv.add_item("StoneShovel", 1)
		var ts: float = v.TILE_SIZE
		var plan := [
			{ "xz": Vector2(8.25, 8.25), "radius": 0.75, "height": 0.9, "kind": "stone", "material": "Ashite", "shape": "round", "jag": 0, "seed": 1 },
			{ "xz": Vector2(14.25, 8.25), "radius": 0.8, "height": 1.0, "kind": "ore", "material": "Ferrite", "shape": "blocky", "jag": 1, "seed": 2 },
		]
		assert_eq(v._edit.lay_boulders(plan), 2, "both boulders are laid (brush %s)" % brush)
		for b: Dictionary in plan:
			var label := "%s boulder (brush %s)" % [b["kind"], brush]
			var mid: Vector2i = v._world_to_tile(b["xz"])
			var top_of := func(t: Vector2i) -> float: return float(v.get_runs_at_tile(t)[-1]["top"])
			var east := mid
			while not v._edit.fill_spans_of(east + Vector2i(1, 0)).is_empty():
				east += Vector2i(1, 0)
			var west := mid
			while not v._edit.fill_spans_of(west - Vector2i(1, 0)).is_empty():
				west -= Vector2i(1, 0)
			var soil := east + Vector2i(1, 0)
			var ground: float = top_of.call(soil)
			var cz := (float(mid.y) + 0.5) * ts
			var edge_top: float = top_of.call(east)
			var aims := {
				"dome top": [Vector3((b["xz"] as Vector2).x, top_of.call(mid), (b["xz"] as Vector2).y), Vector3.UP],
				"edge tile top": [Vector3((float(east.x) + 0.5) * ts, edge_top, cz), Vector3.UP],
				# the smooth skirt drawn over the soil tile east of the edge, sloping down away from the boulder
				"edge over the soil": [Vector3(float(soil.x) * ts + 0.08, lerpf(edge_top, ground, 0.3), cz), Vector3(0.45, 0.89, 0.0).normalized()],
				"base, side face": [Vector3(float(west.x) * ts, ground + v.STEP_HEIGHT * 0.5, cz), Vector3(-1.0, 0.0, 0.0)],
				"base, skirt over the soil": [Vector3(float(west.x) * ts - 0.1, ground + 0.05, cz), Vector3(-0.45, 0.89, 0.0).normalized()],
			}
			for name: String in aims:
				var a: Array = aims[name]
				hand["item"] = "StonePick"
				assert_eq(v._edit.dig_refusal("", a[0], a[1]), "", "a pick may mine the %s at its %s" % [label, name])
				assert_eq(str(v._edit.work_target(a[0], a[1]).get("material", "")), str(b["material"]), "the %s's %s yields its fill" % [label, name])
				if brush:
					var p: Dictionary = v._edit._dig.plan(a[0], a[1], "")
					assert_true(p.is_empty() or str(p["tool"]) == "StonePick", "the brush at the %s's %s digs with the pick" % [label, name])
				hand["item"] = "StoneShovel"
				assert_eq(v._edit.dig_refusal("", a[0], a[1]), "needs_pick", "a shovel on the %s's %s needs a pick" % [label, name])
			# a side-facing hit on the skirt that stepping into the face still leaves over the soil tile is moved too
			var side_skirt := Vector3(float(soil.x) * ts + 0.3, ground + 0.06, cz)
			hand["item"] = "StonePick"
			assert_eq(str(v._edit.work_target(side_skirt, Vector3(1.0, 0.0, 0.0)).get("material", "")), str(b["material"]), "a side hit on the %s's skirt yields its fill" % label)
			# an aim over the boulder's own flank (a filled column) stays on that column, not the peak beside it
			var flank_aim := Vector3((float(east.x) + 0.5) * ts, edge_top + 0.1, cz)
			assert_eq(v._edit.boulder_aim(flank_aim, Vector3.UP)["position"], flank_aim, "an aim over the %s's flank is not moved to its peak" % label)
			var beside := Vector3((float(soil.x) + 0.5) * ts, ground, cz)
			hand["item"] = "StonePick"
			assert_eq(v._edit.dig_refusal("", beside, Vector3.UP), "needs_shovel", "the soil one tile outside the %s needs a shovel" % label)
			hand["item"] = "StoneShovel"
			assert_eq(v._edit.dig_refusal("", beside, Vector3.UP), "", "and a shovel digs it")
			hand["item"] = "StonePick"
			for name: String in ["edge over the soil", "dome top"]:
				var a: Array = aims[name]
				var r := v.mine_block(a[0], a[1], "")
				assert_true(bool(r.get("success", false)), "a pick mines the %s at its %s" % [label, name])
				assert_eq(str(r.get("material", "")), str(b["material"]), "and it yields %s" % b["material"])
			assert_eq(top_of.call(soil), ground, "the soil beside the %s is not dug by a mine on its edge" % label)
		# a taller neighbour of soil a player filled in, or of natural ground, never takes the aim
		var low := Vector2i(10, 40)
		var high := Vector2i(11, 40)
		v._edit._append_edit(high, { "op": "add", "bottom": 2.0, "top": 2.5, "material": "", "fill": "Soil" })
		var skirt := Vector3(float(high.x) * ts - 0.05, 2.2, (float(low.y) + 0.5) * ts)
		assert_eq(v._edit.boulder_aim(skirt, Vector3(-0.45, 0.89, 0.0).normalized())["position"], skirt, "a soil fill beside the aim does not move it")
		v._edit._append_edit(high, { "op": "add", "bottom": 2.5, "top": 2.75, "material": "" })
		assert_eq(v._edit.boulder_aim(skirt, Vector3(-0.45, 0.89, 0.0).normalized())["position"], skirt, "nor does a taller natural top over it")
		inv.free()
		v.free()
