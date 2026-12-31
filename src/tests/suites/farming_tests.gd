extends "res://src/tests/test_support.gd"
## Phase 338 — farming: a hoe tills soil in reach, a seed planted there grows by the world clock, a ripe crop gives
## produce, seeds and Farming XP, and every refusal tells its player why.

const FarmingRules := preload("res://src/world/farming_rules.gd")
const FarmingSlice := preload("res://src/world/farming_slice.gd")
const FarmingWiring := preload("res://src/world/farming_wiring.gd")
const FarmingView := preload("res://src/world/farming_view.gd")
const LooseTable := preload("res://src/world/loose_table.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const I18n := preload("res://src/core/i18n.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const InteractInput := preload("res://src/player/interact_input.gd")

const CELL := Vector2i(1, 0)

func register() -> void:
	_run_test("farming: a hoe tills soil in reach after its work time and wears", _test_till)
	_run_test("farming: tilling without a hoe, on rock, on another clan's ground, out of reach or too fast is refused", _test_till_refusals)
	_run_test("farming: every refusal reaches the asking player with a key in both locales", _test_reasons)
	_run_test("farming: planting needs tilled soil, a seed in the hand and the crop's biome", _test_plant)
	_run_test("farming: a crop reaches each stage at the fabric's time, and a save and load keeps it", _test_growth)
	_run_test("farming: an unripe crop is refused; a ripe one gives produce, seeds and Farming XP", _test_harvest)
	_run_test("farming: a higher Farming tier raises the expected yield", _test_yield)
	_run_test("farming: every crop's stages have a placeholder mesh, and the view draws them", _test_stage_meshes)
	_run_test("farming: spots are bounded per player, left fallow and dug away", _test_bounds)
	_run_test("farming: malformed intents, saves and packets are dropped", _test_malformed)
	_run_test("farming: a peer's view is sent as changes, a bounded number of rows at a time", _test_sync)
	_run_test("farming: the wiring reads soil, rock and another clan's circle off the world", _test_wiring_ground)
	_run_test("farming: a floor under a roof is tilled, not the roof; a slope or a riverbed is no soil", _test_surface_choice)
	_run_test("farming: a dig or flatten takes every spot its brush touches, not only the aimed one", _test_brush_edits)
	_run_test("farming: one spot has one name on both sides of the world seam", _test_seam)
	_run_test("farming: wild plants shed seeds in the biomes that grow them", _test_wild_seeds)
	_run_test("farming: E farms only when there is something to farm", _test_interact)
	_run_test("farming: a plant or harvest marks the farmer for a whole save on leaving", _test_handover)
	_run_test("farming: a station and a tilled spot never share ground", _test_stations)
	_run_test("farming: a refused harvest lets E go on for a moment", _test_backoff)
	_run_test("farming: a floor above a field is told so, and E there goes on to the rod or food (#1059)", _test_levels)
	_run_test("farming: the nearest rows of a crowded view are sent first (#1059)", _test_sync_nearest)
	_run_test("farming: a crowded view draws the nearest spots", _test_nearest)

## A host with one farmer "p1" at the origin holding `item`, on level soil of a temperate grassland.
func _rig(item: String) -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	var inv: Node = reg.get_inventory("p1")
	if item != "":
		inv.add_item(item, 1)
	var hand := _rig_hand(inv, item)
	var w := { "t": 100.0, "days": 5.0, "material": "Soil", "biome": "TemperateGrassland", "land": "", "blocked": false, "roll": 0.0 }
	var s := FarmingSlice.new()
	s.registry = reg
	s.position_of = func(pid: String) -> Array: return [0.0, 10.0, 0.0] if pid == "p1" else []
	s.ground_of = func(_c: Vector2i, _y: float) -> Dictionary: return { "material": w["material"], "y": 10.0, "biome": w["biome"] }
	s.land_refusal = func(_pid: String, _c: Vector2i, _y: float) -> String: return w["land"]
	s.blocked_for = func(_pid: String) -> bool: return w["blocked"]
	s.days = func() -> float: return w["days"]
	s.mono_sec = func() -> float: return w["t"]
	s.roll = func() -> float: return w["roll"]
	add_child(s)
	return { "reg": reg, "slice": s, "w": w, "hand": hand, "inv": inv }

func _free(rig: Dictionary) -> void:
	(rig["slice"] as Node).free()
	(rig["reg"] as Node).free()

## Past the cooldown, do `action` at `cell`.
func _act(rig: Dictionary, action: String, cell: Variant = CELL) -> String:
	rig["w"]["t"] += 5.0
	return rig["slice"].act(action, "p1", cell)

func _hold(rig: Dictionary, item: String, n: int = 1) -> void:
	if item != "":
		rig["inv"].add_item(item, n)
	rig["hand"]["item"] = item

## A rig with `crop` planted at CELL.
func _planted(crop: String) -> Dictionary:
	var rig := _rig("StoneHoe")
	rig["w"]["biome"] = FarmingRules.crop(crop)["biomes"][0]
	_act(rig, "till")
	rig["slice"].tick(60.0)
	_hold(rig, str(FarmingRules.crop(crop)["seed"]))
	assert_eq(_act(rig, "plant"), "", "%s is planted" % crop)
	return rig

func _test_till() -> void:
	var rig := _rig("StoneHoe")
	var s: Node = rig["slice"]
	var told: Array = []
	var on_done := func(pid: String, action: String, reason: String) -> void: told.append([pid, action, reason])
	GameBus.farm_resolved.connect(on_done)
	var fresh: float = rig["inv"].get_durability("StoneHoe")
	assert_eq(_act(rig, "till"), "", "a hoe on soil in reach starts")
	s.tick(FarmingRules.till_seconds() * 0.5)
	assert_eq([s.count(), told.size()], [0, 0], "the work takes its time")
	assert_eq(_act(rig, "till"), "busy", "and only one spot at a time")
	s.tick(FarmingRules.till_seconds())
	assert_eq(s.spot_at(CELL).get("crop", "?"), "", "the spot is tilled and bare")
	assert_eq(told, [["p1", "till", ""]], "the farmer hears of it once")
	assert_true(rig["inv"].get_durability("StoneHoe") < fresh, "the hoe wears")
	assert_eq(_act(rig, "till"), "tilled", "a tilled spot is not tilled again")
	# The checks run again when the time is up.
	assert_eq(_act(rig, "till", Vector2i(2, 0)), "", "another spot starts")
	rig["hand"]["item"] = ""
	s.tick(60.0)
	assert_eq([told[-1], s.count()], [["p1", "till", "no_hoe"], 1], "a hoe put away tills nothing")
	GameBus.farm_resolved.disconnect(on_done)
	_free(rig)

func _test_till_refusals() -> void:
	var rig := _rig("StoneHoe")
	var w: Dictionary = rig["w"]
	assert_eq(_act(rig, "till", Vector2i(9, 0)), "far", "out of reach")
	assert_eq(rig["slice"].act("till", "p1", CELL), "rate", "a second ask at once is over the rate limit")
	for m: String in ["Ferrite", "Sand", "Ashite", ""]:
		w["material"] = m
		assert_eq(_act(rig, "till"), "not_soil", "%s is no soil" % m)
	w["material"] = "Soil"
	for land: String in ["foreign_circle", "newcomer_ground", "not_owner"]:
		w["land"] = land
		assert_eq(_act(rig, "till"), land, "the land refuses: %s" % land)
	w["land"] = ""
	w["blocked"] = true
	assert_eq(_act(rig, "till"), "blocked", "a farmer who is down or riding cannot till")
	w["blocked"] = false
	for item: String in ["", "StonePick"]:
		_hold(rig, item)
		assert_eq(_act(rig, "till"), "no_hoe", "holding '%s' is no hoe" % item)
	assert_eq(rig["slice"].act("till", "nobody", CELL), "no_player", "an unknown player")
	rig["slice"].is_host = false
	assert_eq(_act(rig, "till"), "not_host", "a client decides nothing")
	assert_eq(rig["slice"].count(), 0, "nothing was tilled")
	_free(rig)

func _test_reasons() -> void:
	for reason: String in FarmingSlice.REASONS + ["_tilled", "_planted"]:
		var key := "farm." + reason.substr(1) if reason.begins_with("_") else "farm.refused." + reason
		assert_true(I18n.has_key(key) and _in_catalog(key), "%s has a text in both locales" % key)
	var root := GameRoot.new()
	var told: Array = []
	var on_message := func(key: String, _args: Array, pid: String) -> void: told.append([key, pid])
	GameBus.system_message.connect(on_message)
	root._farming_wiring._on_resolved("p1", "till", "not_soil")
	assert_eq(told, [["farm.refused.not_soil", "p1"]], "a refusal is told to its player alone")
	GameBus.system_message.disconnect(on_message)
	root.free()

## Both translated columns of `key` in the UI catalog are filled in.
func _in_catalog(key: String) -> bool:
	var f := FileAccess.open("res://locale/ui.csv", FileAccess.READ)
	while f != null and not f.eof_reached():
		var row := f.get_csv_line()
		if row.size() >= 3 and row[0] == key:
			return row[1] != "" and row[2] != ""
	return false

func _test_plant() -> void:
	var rig := _rig("SunwheatSeeds")
	assert_eq(_act(rig, "plant"), "not_tilled", "a seed needs tilled soil")
	_hold(rig, "StoneHoe")
	_act(rig, "till")
	rig["slice"].tick(60.0)
	assert_eq(_act(rig, "plant"), "no_seed", "a hoe is no seed")
	_hold(rig, "DuskbeanSeeds")
	assert_eq(_act(rig, "plant"), "wrong_biome", "duskbeans do not grow in the grassland")
	assert_eq(rig["inv"].get_item_count("DuskbeanSeeds"), 1, "and the seed is kept")
	rig["hand"]["item"] = "SunwheatSeeds"
	assert_eq(_act(rig, "plant"), "", "sunwheat does")
	assert_eq([rig["slice"].spot_at(CELL)["crop"], rig["inv"].get_item_count("SunwheatSeeds")], ["Sunwheat", 0], "one seed is spent")
	_hold(rig, "SunwheatSeeds")
	assert_eq(_act(rig, "plant"), "planted", "one crop a spot")
	_free(rig)

func _test_growth() -> void:
	for crop: String in FarmingRules.crops():
		var rig := _planted(crop)
		var s: Node = rig["slice"]
		var step := float(FarmingRules.crop(crop)["stageDays"])
		var born: float = rig["w"]["days"]
		for stage in FarmingRules.last_stage(crop) + 1:
			rig["w"]["days"] = born + step * stage
			assert_eq(s.spot_at(CELL)["stage"], stage, "%s: stage %d on time" % [crop, stage])
			if stage > 0:
				rig["w"]["days"] = born + step * stage - 0.01
				assert_eq(s.spot_at(CELL)["stage"], stage - 1, "%s: and not before" % crop)
				rig["w"]["days"] = born + step * stage
			var saved: Variant = JSON.parse_string(JSON.stringify(s.to_data()))
			s.from_data(saved)
			assert_eq([s.count(), s.spot_at(CELL)["crop"], s.spot_at(CELL)["stage"]], [1, crop, stage], "%s: a save and load keeps stage %d" % [crop, stage])
		rig["w"]["days"] = born + 1000.0
		assert_eq(s.spot_at(CELL)["ripe"], true, "%s stays ripe" % crop)
		_free(rig)

func _test_harvest() -> void:
	var rig := _planted("Sunwheat")
	var s: Node = rig["slice"]
	var inv: Node = rig["inv"]
	assert_eq(_act(rig, "harvest", Vector2i(2, 0)), "no_crop", "nothing grows there")
	assert_eq(_act(rig, "harvest"), "unripe", "a sprout is not harvested")
	assert_eq(s.spot_at(CELL)["crop"], "Sunwheat", "and stays")
	rig["w"]["days"] += 100.0
	var heard: Array = []
	var on_got := func(pid: String, work: String, items: Dictionary, _lost: Dictionary) -> void: heard.append([pid, work, items])
	GameBus.items_gathered.connect(on_got)
	var xp: int = rig["reg"].get_skill_xp("p1", "Farming")
	assert_eq(_act(rig, "harvest"), "", "a ripe one is")
	GameBus.items_gathered.disconnect(on_got)
	var row := FarmingRules.crop("Sunwheat")
	assert_eq([inv.get_item_count("Sunwheat"), inv.get_item_count("SunwheatSeeds")], [int(row["yield"][0]), int(row["seeds"][0])], "the lowest roll gives the least")
	assert_eq(rig["reg"].get_skill_xp("p1", "Farming") - xp, int(WorkSkills.gather_row("crop")["xp"]), "Farming grows by its row")
	assert_eq(heard, [["p1", "farm", { "Sunwheat": int(row["yield"][0]), "SunwheatSeeds": int(row["seeds"][0]) }]], "the farmer reads what came in")
	assert_eq([s.count(), s.spot_at(CELL)["crop"]], [1, ""], "the bed stays tilled")
	assert_true(WorkSkills.UNWIRED.is_empty(), "every work row has a grant site")
	_free(rig)
	# A full pack: the ripe crop waits.
	rig = _planted("Sunwheat")
	rig["w"]["days"] += 100.0
	for id: String in GameData.ITEMS:
		if not id in ["Sunwheat", "SunwheatSeeds"]:
			rig["inv"].add_item(id, 1)
	assert_eq(_act(rig, "harvest"), "full", "a full pack takes no harvest")
	assert_eq([rig["slice"].spot_at(CELL)["ripe"], rig["inv"].get_item_count("Sunwheat")], [true, 0], "and the crop stays")
	_free(rig)

func _test_yield() -> void:
	var rng := RandomNumberGenerator.new()
	var sums: Array = []
	for tier: String in ["novice", "journeyman", "master"]:
		rng.seed = 338
		var factor := WorkSkills.bonus_factor("Farming", tier)
		var total := 0
		for i in 2000:
			total += int(FarmingRules.harvest_of("Sunwheat", factor, rng.randf(), rng.randf(), rng.randf())["Sunwheat"])
		sums.append(total)
	assert_true(sums[0] < sums[1] and sums[1] < sums[2], "the same rolls give more at a higher tier (%s)" % str(sums))
	assert_eq(WorkSkills.bonus_skill("farm", "yield"), "Farming", "the bonus is Farming's")
	var row := FarmingRules.crop("Duskbean")
	assert_eq(FarmingRules.harvest_of("Duskbean", 1.0, 0.9999, 0.9999, 0.9999), { "Duskbean": int(row["yield"][1]), "DuskbeanSeeds": int(row["seeds"][1]) }, "the highest roll gives the most")

func _test_stage_meshes() -> void:
	var view := FarmingView.new()
	add_child(view)
	var spots := { Vector2i(0, -1): [1.0, "", 0] }
	for crop: String in FarmingRules.crops():
		for stage in FarmingRules.last_stage(crop) + 1:
			var key := FarmingRules.mesh_key(crop, stage)
			assert_true(AssetOverlay.has_key("meshes", key), "the manifest lists %s" % key)
			assert_true(AssetOverlay.load_mesh(key) != null, "%s is a mesh" % key)
			spots[Vector2i(stage, crop.length())] = [1.0, crop, stage]
	view.show_view(spots, Vector3.ZERO)
	assert_eq(view.drawn(), spots.size(), "every spot is drawn")
	view.show_view({}, Vector3.ZERO)
	assert_eq(view.drawn(), 0, "and gone with its spot")
	view.free()

func _test_bounds() -> void:
	var rig := _rig("StoneHoe")
	var s: Node = rig["slice"]
	for i in FarmingRules.max_spots(true):
		s._put(Vector2i(100 + i, 0), { "y": 10.0, "crop": "", "planted": 5.0, "owner": "p1", "biome": "Taiga", "material": "Soil" })
	assert_eq(_act(rig, "till"), "too_many", "a player's spots are capped")
	s.on_ground_edited(Vector2i(200, 0), 0.5, 9.5, 10.0)
	assert_eq(s.count(), FarmingRules.max_spots(true) - 1, "a dig takes the spot on it")
	s.on_ground_edited(Vector2i(202, 0), 0.5, -40.0, -39.0)
	assert_eq(s.count(), FarmingRules.max_spots(true) - 1, "a tunnel far under does not")
	assert_eq(_act(rig, "till"), "", "and frees its place")
	s.tick(60.0)
	rig["w"]["days"] += FarmingRules.fallow_days() - 0.5
	s.sweep()
	assert_true(s.count() > 1, "spots last their fallow days")
	rig["w"]["days"] += 1.0
	s.sweep()
	assert_eq([s.count(), s._owned, s._buckets], [0, {}, {}], "untended, the ground takes them back")
	_free(rig)

func _test_malformed() -> void:
	for args: Dictionary in [{}, { "sx": 1 }, { "sx": NAN, "sz": 0 }, { "sx": 0.5, "sz": 0 }, { "sx": "1", "sz": 0 }, { "sx": 1e30, "sz": 0 }]:
		assert_true(FarmingSlice.cell_of(args) == null, "%s names no spot" % str(args))
	assert_eq(FarmingSlice.cell_of({ "sx": -3.0, "sz": 4 }), Vector2i(-3, 4), "whole numbers do")
	var rig := _rig("StoneHoe")
	var s: Node = rig["slice"]
	assert_eq(_act(rig, "till", null), "bad_args", "no spot")
	assert_eq(_act(rig, "burn"), "bad_args", "no such action")
	s.from_data({ "1:2": [1.0, "Sunwheat", 2.0, "p1", "Taiga", "Soil"], "x:2": [1.0, "", 2.0, "p1", "", ""], "3:3": [1.0, "Weed", 2.0, "p1", "", ""],
		"4:4": "junk", "5:5": [NAN, "", 0.0, "", "", ""] })
	assert_eq(s.count(), 1, "only the sound row loads")
	s.is_host = false
	s.apply_view({ "reset": true, "set": [[1, 1, 2.0, "Sunwheat", 99], [1, 2, 2.0, "Weed", 0], [1], "x", [1, 3, NAN, "", 0]], "gone": "x" })
	assert_eq([s.count(), s.spot_at(Vector2i(1, 1))["stage"]], [1, FarmingRules.last_stage("Sunwheat")], "a client keeps only sound rows, the stage clamped")
	s.apply_view({ "gone": [[1, 1], [9], null] })
	assert_eq(s.count(), 0, "and drops what the host drops")
	_free(rig)

func _test_sync() -> void:
	var now := {}
	for i in FarmingWiring.MAX_ROWS + 10:
		now[Vector2i(i, 0)] = [1.0, "Sunwheat", 0]
	var first := FarmingWiring.delta_of({}, now, true)
	assert_eq([(first["set"] as Array).size(), first["reset"]], [FarmingWiring.MAX_ROWS, true], "the first packet replaces, and is bounded")
	var second := FarmingWiring.delta_of(first["held"], now, false)
	assert_eq((second["set"] as Array).size(), 10, "the rest follow")
	assert_eq(FarmingWiring.delta_of(second["held"], now, false)["set"], [], "then nothing is sent")
	var later := now.duplicate()
	later.erase(Vector2i(0, 0))
	later[Vector2i(1, 0)] = [1.0, "Sunwheat", 1]
	var third := FarmingWiring.delta_of(second["held"], later, false)
	assert_eq([third["set"], third["gone"]], [[[1, 0, 1.0, "Sunwheat", 1]], [[0, 0]]], "a grown stage and a lost spot are one row each")
	var rig := _planted("Sunwheat")
	assert_eq(rig["slice"].view_near(0.0, 0.0, 96.0), { CELL: [10.0, "Sunwheat", 0] }, "a peer in range sees the crop")
	assert_eq(rig["slice"].view_near(500.0, 0.0, 96.0), {}, "one far away does not")
	_free(rig)

class CircleStub extends Node:
	var sid := 0
	func foreign_circle_at(_pid: String, _xz: Vector2) -> int:
		return sid

func _test_wiring_ground() -> void:
	var root := GameRoot.new()
	var voxel := _make_voxel()
	var biome := FixedBiomeStub.new()
	add_child(biome)
	root._voxel = voxel
	voxel.terrain_slice = biome
	var circles := CircleStub.new()
	add_child(circles)
	voxel.structures = circles
	var w: RefCounted = root._farming_wiring
	var cell := Vector2i(10, 10)
	biome.biome = "TemperateForest"
	var g: Dictionary = w.ground_at(cell, 2.0)
	assert_eq([g.get("material"), g.get("y")], ["Soil", 2.0], "level forest ground is soil")
	circles.sid = 4
	assert_eq(w.land_refusal("p1", cell, 2.0), "foreign_circle", "another clan's circle refuses")
	circles.sid = 0
	assert_true(w.land_refusal("p1", cell, 2.0) in ["", "newcomer_ground"], "free land does not")
	var owned := OwnedStub.new()
	add_child(owned)
	root._structures = owned
	assert_true(w.land_refusal("p1", cell, 2.0) in ["not_owner", "newcomer_ground"], "another player's structure refuses")
	root._structures = null
	owned.free()
	var trees := TreeSlice.new()
	root._tree = trees
	var side := FarmingRules.spot_metres()
	trees._trees["t"] = { "position": Vector3((cell.x + 0.5) * side, 2.0, (cell.y + 0.5) * side) }
	assert_true(w.occupied_at(cell, 2.0), "a tree takes the spot")
	assert_true(not w.occupied_at(cell + Vector2i(1, 0), 2.0), "but not the one beside it")
	assert_true(trees.any_position(func(at: Vector3) -> bool: return at.y == 2.0), "the trees are tested where they are")
	assert_false(trees.any_position(func(_at: Vector3) -> bool: return false), "and none passes a test that fails")
	trees._trees.clear()
	root._tree = null
	trees.free()
	voxel.structures = null
	voxel.terrain_slice = null
	circles.free()
	voxel.free()
	biome.free()
	root._voxel = null
	root.free()

## Every block belongs to a structure nobody but its owner may edit.
class OwnedStub extends Node:
	func edit_blocker(_player_id: String, _pos: Vector3) -> String:
		return "not_owner"

## Terrain of one natural height with no biome of its own.
class HeightStub extends "res://src/terrain/terrain_slice.gd":
	var height := 0.0
	func get_height_at(_world_pos: Vector2) -> float:
		return height

## A root over the flat 2 m chunk in a forest, its farming slice and the voxel world it reads.
func _ground_rig() -> Dictionary:
	var root := GameRoot.new()
	var voxel := _make_voxel()
	var biome := FixedBiomeStub.new()
	add_child(biome)
	biome.biome = "TemperateForest"
	voxel.terrain_slice = biome
	root._voxel = voxel
	var s := FarmingSlice.new()
	add_child(s)
	root._farming_wiring.slice = s
	return { "root": root, "voxel": voxel, "biome": biome, "slice": s, "w": root._farming_wiring }

func _free_ground(g: Dictionary) -> void:
	g["voxel"].terrain_slice = null
	g["root"]._voxel = null
	g["w"].slice = null
	for k: String in ["slice", "voxel", "biome"]:
		(g[k] as Node).free()
	(g["root"] as Node).free()

func _spot(y: float) -> Dictionary:
	return { "y": y, "crop": "", "planted": 0.0, "owner": "p1", "biome": "TemperateForest", "material": "Soil" }

func _test_surface_choice() -> void:
	var g := _ground_rig()
	var w: RefCounted = g["w"]
	var edit: Object = g["voxel"]._edit
	for t: Vector2i in FarmingWiring._tiles_of(Vector2i(10, 10)):
		edit._append_edit(t, { "op": "add", "bottom": 4.5, "top": 4.75, "material": "ThornwoodPlank" }, false)
	var floor_ground: Dictionary = w.ground_at(Vector2i(10, 10), 2.0)
	assert_eq([floor_ground.get("material"), floor_ground.get("y")], ["Soil", 2.0], "the floor under a roof is soil")
	assert_eq(w.ground_at(Vector2i(10, 10), 4.75).get("material"), "ThornwoodPlank", "on the roof it is the roof")
	for t: Vector2i in FarmingWiring._tiles_of(Vector2i(12, 10)):
		edit._append_edit(t, { "op": "add", "bottom": 2.0, "top": 2.5, "material": "ThornwoodPlank" }, false)
	assert_eq(w.ground_at(Vector2i(12, 10), 2.0).get("material"), "ThornwoodPlank", "soil under a block is not reached")
	edit._append_edit(Vector2i(28, 20), { "op": "remove", "bottom": 1.75, "top": 2.0 }, false)
	assert_eq(w.ground_at(Vector2i(14, 10), 2.0).get("y"), 2.0, "two steps of unevenness are level, the bed on the highest")
	edit._append_edit(Vector2i(28, 20), { "op": "remove", "bottom": 1.5, "top": 1.75 }, false)
	assert_eq(w.ground_at(Vector2i(14, 10), 2.0), {}, "a steeper spot is not")
	var land := HeightStub.new()
	add_child(land)
	g["root"]._terrain = land
	var sea: float = TerrainSlice.WorldShape.sea_level()
	land.height = sea - 20.0
	assert_true(w._under_water(Vector2(20.5, 20.5), sea - 2.0), "a bed under water cannot be tilled")
	assert_false(w._under_water(Vector2(20.5, 20.5), sea + 50.0), "ground raised out of it can")
	land.height = sea + 5000.0
	assert_false(w._under_water(Vector2(20.5, 20.5), land.height), "nor is dry land under water")
	g["root"]._terrain = null
	land.free()
	_free_ground(g)

func _test_brush_edits() -> void:
	for op: String in ["dig", "flatten"]:
		var g := _ground_rig()
		var voxel: VoxelSlice = g["voxel"]
		var s: Node = g["slice"]
		voxel._edit.brush_enabled = true
		voxel.terrain_slice = null   # the plain test ground the brush suites dig
		var inv := InventorySlice.new()
		add_child(inv)
		voxel.inventory_slice = inv
		inv.add_item("StoneShovel", 1)
		_rig_hand(inv, "StoneShovel")
		if op == "flatten":   # a bump on the neighbouring spot, for the flatten to cut
			voxel._edit._append_edit(Vector2i(34, 32), { "op": "add", "bottom": 2.0, "top": 2.5, "material": "" }, false)
		s._put(Vector2i(17, 16), _spot(2.0))   # tiles 34 and 35: beside the aimed tile 33
		s._put(Vector2i(24, 16), _spot(2.0))
		GameBus.ground_tiles_edited.connect(g["w"]._on_tiles_edited)
		var aim := Vector3(16.75, 2.0, 16.25)
		var r: Variant = voxel.mine_block(aim, Vector3.UP) if op == "dig" else voxel._edit.shape_ground("flatten", aim, Vector3.UP, "")
		GameBus.ground_tiles_edited.disconnect(g["w"]._on_tiles_edited)
		assert_true(bool(r["success"]), "the %s succeeded (%s)" % [op, str(r)])
		assert_eq(s.spot_at(Vector2i(17, 16)), {}, "the %s took the spot beside the aimed one" % op)
		assert_eq(s.count(), 1, "and left the one out of its reach")
		voxel.inventory_slice = null
		inv.free()
		_free_ground(g)

func _test_seam() -> void:
	var lap := FarmingSlice.lap()
	var half := int(lap * 0.5)
	assert_eq(FarmingSlice.cell_at(half + 3.5, 0.5), FarmingSlice.cell_at(-half + 3.5, 0.5), "a point past the seam is the same spot")
	assert_eq(FarmingSlice.cell_of({ "sx": half + 3, "sz": 0 }), Vector2i(-half + 3, 0), "and an intent names it the same")
	var rig := _rig("StoneHoe")
	var s: Node = rig["slice"]
	var here := [half + 2.5, 10.0, 0.5]
	s.position_of = func(_pid: String) -> Array: return here
	assert_eq(_act(rig, "till", FarmingSlice.cell_at(half + 3.5, 0.5)), "", "a farmer past the seam reaches the spot ahead")
	s.tick(60.0)
	here[0] = -half + 2.5
	assert_eq(_act(rig, "till", Vector2i(-half + 3, 0)), "tilled", "from the other side it is already tilled")
	for x: float in [half + 2.5, -half + 2.5, half - 10.0]:
		assert_eq(s.view_near(x, 0.0, 96.0).size(), 1, "it is seen from x = %.1f" % x)
	var view := FarmingView.new()
	add_child(view)
	view.show_view(s.view_near(half - 10.0, 0.0, 96.0), Vector3(-(half - 32), 0.0, 0.0))
	var bed := view._nodes.values()[0]["node"] as Node3D
	assert_true(absf(bed.position.x - 35.5) < 0.01, "the bed is drawn beside the player, not a lap away (%.2f)" % bed.position.x)
	view.free()
	_free(rig)

func _test_wild_seeds() -> void:
	for crop: String in FarmingRules.crops():
		var seed_item := str(FarmingRules.crop(crop)["seed"])
		var found := 0
		for biome: String in FarmingRules.crop(crop)["biomes"]:
			for i in 400:
				found += int(LooseTable.seeds_of(biome, "%d:0" % i, 1000.0).get(seed_item, 0))
		assert_true(found > 0, "%s turns up where it grows" % seed_item)
	assert_eq(LooseTable.seeds_of("Desert", "1:0", 1000.0), {}, "a desert gives none")
	assert_eq(LooseTable.seeds_of("Taiga", "7:0", 5.0), LooseTable.seeds_of("Taiga", "7:0", 5.0), "a pick's seeds are settled by the pick")

func _test_interact() -> void:
	var i := InteractInput.new()
	var calls := [0]
	var press := InputEventKey.new()
	press.keycode = KEY_E
	press.physical_keycode = KEY_E
	press.pressed = true
	assert_false(i.try_farm(press, true), "nothing wired, nothing farmed")
	i.farm_use = func() -> bool:
		calls[0] += 1
		return false
	assert_false(i.try_farm(press, true), "with nothing to farm the key goes on to the rod and the food")
	i.farm_use = func() -> bool:
		calls[0] += 1
		return true
	assert_true(i.try_farm(press, true), "with something to farm it stops here")
	assert_false(i.try_farm(press, false), "a dead player farms nothing")
	for chord: String in ["shift_pressed", "ctrl_pressed"]:
		var near_miss := press.duplicate() as InputEventKey
		near_miss.set(chord, true)
		assert_false(i.try_farm(near_miss, true), "%s and E is a lock pick or a hit, not farming" % chord)
	assert_eq(calls[0], 2, "and is not asked")

func _test_handover() -> void:
	var root := GameRoot.new()
	var reg := PlayerRegistry.new()
	add_child(reg)
	root._registry = reg
	var w: RefCounted = root._farming_wiring
	for action: String in ["plant", "harvest"]:
		root._persistence_wiring._handovers.clear()
		w._on_resolved("p1", action, "unripe")
		assert_false(root._persistence_wiring._handovers.has("p1"), "a refused %s moves nothing" % action)
		w._on_resolved("p1", action, "")
		assert_true(root._persistence_wiring._handovers.has("p1"), "a %s moves the pack and the field together" % action)
	root._registry = null
	reg.free()
	root.free()

func _test_stations() -> void:
	var rig := _planted("Sunwheat")
	var root := GameRoot.new()
	var w: RefCounted = root._farming_wiring
	var station := StationSlice.new()
	add_child(station)
	root._station = station
	w.slice = rig["slice"]
	var type := str(station.placeable_station_types()[0])
	station.ground_guard = w.station_refusal
	assert_eq(station.placement_blocker(type, Vector3(1.5, 10.0, 0.5)), "tilled_ground", "no station on a field")
	assert_eq(station.placement_blocker(type, Vector3(1.5, 30.0, 0.5)), "", "one far above is free")
	assert_true(I18n.has_key("reason.tilled_ground") and _in_catalog("reason.tilled_ground"), "and says why")
	station.place_station(type, Vector3(2.5, 10.0, 0.5))
	rig["slice"].occupied = w.station_on
	_hold(rig, "StoneHoe", 0)
	assert_eq(_act(rig, "till", Vector2i(2, 0)), "occupied", "nothing is tilled under a station")
	w.slice = null
	root._station = null
	station.free()
	root.free()
	_free(rig)

func _test_backoff() -> void:
	var root := GameRoot.new()
	var w: RefCounted = root._farming_wiring
	root._is_client = true
	var before: int = w._harvest_refused_ms
	w._on_message("farm.refused.unripe", [], "")
	assert_eq(w._harvest_refused_ms, before, "an unripe crop is no reason to step aside")
	w._on_message("farm.refused.full", [], "")
	assert_true(w._harvest_refused_ms > before, "a full pack is")
	root.free()

func _test_levels() -> void:
	var rig := _planted("Sunwheat")
	var s: Node = rig["slice"]
	var w: Dictionary = rig["w"]
	w["y"] = 10.0
	w["here_y"] = 10.0
	s.position_of = func(_pid: String) -> Array: return [0.0, w["here_y"], 0.0]
	s.ground_of = func(_c: Vector2i, _y: float) -> Dictionary: return { "material": w["material"], "y": w["y"], "biome": w["biome"] }
	_hold(rig, "StoneHoe")
	assert_eq(_act(rig, "till"), "tilled", "the bed itself is already tilled")
	for height: float in [2.5, 8.0]:   # within the reach in height, and beyond it
		w["y"] = 10.0 + height
		w["here_y"] = 10.0 + height
		assert_eq(_act(rig, "till"), "tilled_level", "a floor %.1f m above the field has no bed, and says where it is" % height)
	w["material"] = "Ferrite"
	assert_eq(_act(rig, "till"), "not_soil", "a floor that is no soil says that")
	assert_eq(s.count(), 1, "nothing was tilled there")
	assert_eq(_act(rig, "harvest"), "far", "the field below is out of reach")
	# The key on this machine: E on the roof does not ask for the crop below.
	w["days"] += 100.0
	assert_true(s.spot_in_reach(CELL, 10.0)["ripe"], "beside the field the ripe crop is in reach")
	assert_eq(s.spot_in_reach(CELL, 18.0), {}, "from the roof it is not")
	var root := GameRoot.new()
	var body := PlayerSlice.new()
	add_child(body)
	var inv := InventorySlice.new()
	add_child(inv)
	root._player = body
	root._inventory = inv
	var farming: RefCounted = root._farming_wiring
	farming.slice = s
	var asked: Array = []
	var on_ask := func(action: String, _args: Dictionary, _pid: String) -> void: asked.append(action)
	s.is_host = false   # the intent is only watched
	GameBus.farm_intent.connect(on_ask)
	for y: float in [10.0, 18.0]:
		body.spawn_at(Vector3(1.5, y, 0.5))
		assert_eq(farming.use_here(), y == 10.0, "E at %.0f m %s" % [y, "harvests" if y == 10.0 else "goes on to the rod and the food"])
	inv.add_item("StoneHoe", 1)
	_rig_hand(inv, "StoneHoe")
	assert_true(farming.use_here(), "a hoe on the roof")
	GameBus.farm_intent.disconnect(on_ask)
	assert_eq(asked, ["harvest", "till"], "asks to till the roof, not to harvest the field")
	farming.slice = null
	root._player = null
	root._inventory = null
	inv.free()
	body.free()
	root.free()
	_free(rig)

func _test_sync_nearest() -> void:
	var now := {}
	for i in FarmingWiring.MAX_ROWS * 2:
		now[Vector2i(i, 0)] = [1.0, "", 0]
	var last := FarmingWiring.MAX_ROWS * 2 - 1
	var first := FarmingWiring.delta_of({}, now, true, Vector2(last + 0.5, 0.5))
	var sent: Array = (first["set"] as Array).map(func(r: Array) -> int: return r[0])
	assert_eq(sent.size(), FarmingWiring.MAX_ROWS, "one packet's worth")
	assert_eq([sent[0], sent.min()], [last, FarmingWiring.MAX_ROWS], "the field underfoot leads, the far half waits")
	assert_eq(FarmingWiring.delta_of(first["held"], now, false, Vector2(last + 0.5, 0.5))["set"].size(), FarmingWiring.MAX_ROWS, "and follows")
	# Beside the seam the spots on its far side are the near ones.
	var lap := FarmingSlice.lap()
	var seam := {}
	for i in FarmingWiring.MAX_ROWS:
		seam[Vector2i(10 + i, 0)] = [1.0, "", 0]
	var over := FarmingSlice.cell_at(-lap * 0.5 + 1.0, 0.0)
	seam[over] = [1.0, "", 0]
	var row: Array = FarmingWiring.delta_of({}, seam, true, Vector2(lap * 0.5 - 1.0, 0.5))["set"][0]
	assert_eq(Vector2i(row[0], row[1]), over, "the distance goes the short way round the world")

func _test_nearest() -> void:
	var view := {}
	for i in FarmingView.MAX_DRAWN + 5:
		view[Vector2i(i, 0)] = [1.0, "", 0]
	var kept := FarmingView.nearest(view, Vector2(float(FarmingView.MAX_DRAWN + 5), 0.0))
	assert_eq(kept.size(), FarmingView.MAX_DRAWN, "the view is capped")
	assert_true(kept.has(Vector2i(FarmingView.MAX_DRAWN + 4, 0)), "the spot underfoot is kept")
	assert_false(kept.has(Vector2i(0, 0)), "the farthest is left out")
