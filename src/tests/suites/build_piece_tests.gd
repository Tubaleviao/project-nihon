extends "res://src/tests/test_support.gd"
## Phase 402 — building in pieces: the cells of every piece and rotation on every kind of ground, one answer for the ghost
## and the host, every refusal with its reason and nothing spent, all or nothing, what a client may ask, the price of
## a shelter and what taking it down gives back, and a client's prediction.

const StructureSlice := preload("res://src/structure/structure_slice.gd")
const ClanSlice := preload("res://src/clan/clan_slice.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const BuildPlacement := preload("res://src/terrain/build_placement.gd")
const BuildPlacer := preload("res://src/player/build_placer.gd")
const ShelterRule := preload("res://src/world/shelter_rule.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")

const WOOD := "Thornwood"
const TILE := VoxelConsts.TILE_SIZE
const STEP := VoxelConsts.STEP_HEIGHT

func register() -> void:
	_run_test("build pieces: the table's cells, turned four ways, stay inside its cap and leave a doorway open", _test_footprints)
	_run_test("build pieces: the ghost's cells are the cells the host fills, on flat ground", _test_cells_flat)
	_run_test("build pieces: the ghost's cells are the cells the host fills, on a slope", _test_cells_slope)
	_run_test("build pieces: the ghost's cells are the cells the host fills, against a wall", _test_cells_wall)
	_run_test("build pieces: the ghost's cells are the cells the host fills, across a chunk border", _test_cells_border)
	_run_test("build pieces: a wall fills down to uneven ground and lines its top up with the wall beside it", _test_fill_and_align)
	_run_test("build pieces: every refusal has a line in both locales, is the same from the ghost and the host, and spends nothing", _test_refusals)
	_run_test("build pieces: a piece whose last cell is refused places none of them", _test_all_or_nothing)
	_run_test("build pieces: the index refuses a piece for whose land it is and for what the wood can carry", _test_index_refusals)
	_run_test("build pieces: three walls and a roof shelter a bed for at most 40 logs, and give back no more", _test_shelter_cost)
	_run_test("build pieces: the host refuses an unknown piece, a bad rotation, an anchor out of reach and a rushed intent", _test_host_validates)
	_run_test("build pieces: the host builds with the block its own record says is selected, never one the client names", _test_material_is_hosts)
	_run_test("build pieces: a malformed or oversized piece on the wire changes nothing", _test_wire_bounds)
	_run_test("build pieces: a client predicts a whole piece, keeps it when confirmed and rolls it back whole", _test_prediction)

# --- rigs -----------------------------------------------------------------------------------

## A host world of two chunks side by side whose ground is `height(tile)`, the local player with a hammer in the hand.
func _world(height: Callable = func(_t: Vector2i) -> float: return 2.0, logs: int = 4000) -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("host")
	var clans := ClanSlice.new()
	clans.registry = reg
	add_child(clans)
	var st := StructureSlice.new()
	st.registry = reg
	st.clans = clans
	st.now_hour = func() -> int: return 0
	st.mono_sec = func() -> float: return 1000.0
	add_child(st)
	var v := VoxelSlice.new()
	add_child(v)
	for cx in 2:
		var hm: Array = []
		for z in 64:
			for x in 64:
				hm.append(float(height.call(Vector2i(cx * 64 + x, z))))
		v.build_chunk(Vector2i(cx, 0), hm)
	v._build.sink = {}   # the cells are under test, not the meshes: nothing is remeshed
	v.is_authoritative = true
	v.player_registry = reg
	v.structures = st
	st.remove_block = v.remove_structure_block
	var inv := InventorySlice.new()
	add_child(inv)
	inv._max_weight = 1.0e9
	inv._max_slots = 100
	inv.add_item("StoneHammer", 1)
	inv.add_item(WOOD, logs)
	var hand := _rig_hand(inv, "StoneHammer")
	v.inventory_slice = inv
	v.set_place_material(WOOD)
	return { "reg": reg, "clans": clans, "st": st, "v": v, "inv": inv, "hand": hand }

func _free_world(w: Dictionary) -> void:
	for k in ["v", "st", "clans", "reg", "inv"]:
		w[k].free()

## An aim at the top of `tile`, or at the face `normal` of what stands there, `y` up.
func _aim(v: VoxelSlice, tile: Vector2i, normal: Vector3 = Vector3.UP, y: float = NAN) -> Dictionary:
	var at := Vector3((float(tile.x) + 0.5) * TILE, v.column_top_at_tile(tile) if is_nan(y) else y, (float(tile.y) + 0.5) * TILE)
	at += Vector3(normal.x, 0.0, normal.z) * TILE * 0.5
	return { "position": at, "normal": normal, "exact": BuildPlacer.WorldPos.from_scene(at, Vector2i.ZERO) }

## Every solid slab of the tiles round `tile`: `{ [x, z, k]: material }` of what was built there.
func _built(v: VoxelSlice, tile: Vector2i, reach: int = 9) -> Dictionary:
	var out := {}
	for x in range(tile.x - reach, tile.x + reach + 1):
		for z in range(tile.y - reach, tile.y + reach + 1):
			for run: Dictionary in v.get_runs_at_tile(Vector2i(x, z)):
				if str(run.get("material", "")) != "":
					for k in range(BuildPieces.steps_of(run["bottom"]), BuildPieces.steps_of(run["top"])):
						out[[x, z, k]] = str(run["material"])
	return out

static func _cells(list: Array) -> Dictionary:
	var out := {}
	for sp: Array in list:
		for i in int(sp[2]):
			out[[(sp[0] as Vector2i).x, (sp[0] as Vector2i).y, int(sp[1]) + i]] = WOOD
	return out

## The placer of a player who picked `piece` turned `rotation`.
func _placer(piece: String, rotation: int) -> BuildPlacer:
	var pl := BuildPlacer.new()
	pl.piece = piece
	pl.rotation = rotation
	return pl

## Ask the ghost, click, and check the world holds exactly the ghost's cells (or none, for the reason the ghost gave).
## Returns the ghost's reason.
func _click(w: Dictionary, pl: BuildPlacer, aim: Dictionary, tag: String) -> String:
	var v: VoxelSlice = w["v"]
	var ghost := pl.ask(v, aim)
	var tile: Vector2i = ghost.get("tile", Vector2i.ZERO)
	var before := _built(v, tile)
	var told: Array = []
	var on := func(_pid: String, _action: String, ok: bool, reason: String) -> void:
		if not ok:
			told.append(reason)
	GameBus.structure_resolved.connect(on)
	v._edit._place._last_ms.clear()   # the pace is another test's
	assert_true(pl.click(v, w["inv"], aim), "%s: the click is a building click" % tag)
	GameBus.structure_resolved.disconnect(on)
	var got := _built(v, tile)
	for c in before:
		got.erase(c)
	var why := str(ghost["reason"])
	if why == "":
		assert_eq(got, _cells(ghost["cells"]), "%s: the host fills the ghost's cells" % tag)
		assert_eq(told, [], "%s: and refuses nothing" % tag)
	else:
		assert_true(got.is_empty(), "%s: refused (%s), so nothing is built" % [tag, why])
		assert_eq(told, [why], "%s: the host gives the ghost's reason" % tag)
	return why

## Every piece and rotation at its own spot of `w`; `spot(i) -> aim`. The reasons, in order.
func _sweep(w: Dictionary, spot: Callable) -> Array:
	var out: Array = []
	var i := 0
	for piece: String in BuildPieces.ids():
		for rotation in 4:
			out.append(_click(w, _placer(piece, rotation), spot.call(i), "%s turned %d" % [piece, rotation]))
			i += 1
	return out

static func _spot(i: int) -> Vector2i:
	return Vector2i(8 + (i % 5) * 11, 8 + (i / 5) * 14)

# --- the geometry ----------------------------------------------------------------------------

func _test_footprints() -> void:
	assert_eq(BuildPieces.ids(), ["block", "wall", "doorway", "floor", "roof"], "the pieces, in the order N cycles them")
	assert_eq(BuildPieces.next("roof"), "block", "and round again")
	var flat := func(_t: Vector2i) -> Array: return [{ "bottom": -96.0, "top": 2.0, "material": "" }]
	for id: String in BuildPieces.ids():
		var p := BuildPieces.piece(id)
		var shapes := {}
		for rotation in 4:
			var got := BuildPieces.spans(p, Vector2i(5, 5), 16, rotation, flat)
			assert_eq(str(got["reason"]), "", "%s fits flat ground" % id)
			assert_true(BuildPieces.count(got["spans"]) <= BuildPieces.max_cells(), "%s is inside the cap" % id)
			assert_eq(BuildPieces.count(got["spans"]), BuildPieces.count(BuildPieces.spans(p, Vector2i(5, 5), 16, 0, flat)["spans"]), "%s keeps its size turned" % id)
			shapes[str(_cells(got["spans"]).keys())] = true
		assert_eq(shapes.size() > 1, int(p["width"]) != int(p["depth"]) or int(p["width"]) > 1, "%s: turning moves it" % id)
	var wall := BuildPieces.spans(BuildPieces.piece("wall"), Vector2i(0, 0), 16, 0, flat)["spans"] as Array
	assert_eq([wall.size(), int(wall[0][2])], [4, 20], "a wall is 2 m wide and 2.5 m high")
	var door := BuildPieces.spans(BuildPieces.piece("doorway"), Vector2i(0, 0), 16, 0, flat)["spans"] as Array
	var holes := door.filter(func(sp: Array) -> bool: return int(sp[1]) > 16)
	assert_eq(holes.size(), 2, "a doorway's opening is two tiles wide")
	assert_true(float(int(holes[0][1]) - 16) * STEP >= 1.8 and TILE * 2.0 >= 0.5, "and a player fits under its lintel")

func _test_cells_flat() -> void:
	var w := _world()
	var why := _sweep(w, func(i: int) -> Dictionary: return _aim(w["v"], _spot(i)))
	assert_eq(why.count(""), 16, "everything but a roof stands on flat ground")
	assert_eq(why.count("roof_needs_wall"), 4, "a roof is refused there")
	_free_world(w)

func _test_cells_slope() -> void:
	# 0.125 m up per tile along x: steep enough that the columns of a piece start at different heights.
	var w := _world(func(t: Vector2i) -> float: return 2.0 + STEP * float(t.x))
	var why := _sweep(w, func(i: int) -> Dictionary: return _aim(w["v"], _spot(i)))
	assert_eq(why.slice(0, 16).count(""), 16, "a slab, walls, doorways and floors stand on a slope (%s)" % str(why))
	var spans: Array = _placer("wall", 0).ask(w["v"], _aim(w["v"], Vector2i(30, 60)))["cells"]
	var starts := {}
	for sp: Array in spans:
		starts[int(sp[1])] = true
	assert_eq(starts.size(), 4, "each column of the wall starts on its own ground")
	_free_world(w)

func _test_cells_wall() -> void:
	var w := _world()
	var v: VoxelSlice = w["v"]
	for i in 20:
		assert_eq(_click(w, _placer("wall", 0), _aim(v, _spot(i)), "wall %d" % i), "", "a wall to aim at")
	# The wall stands on z = spot; its inner face looks along +z.
	var why := _sweep(w, func(i: int) -> Dictionary: return _aim(v, _spot(i), Vector3(0, 0, 1), 3.3))
	assert_eq(why.count(""), 20, "every piece goes against a wall, the roof on top of it (%s)" % str(why))
	var tops := {}
	for i in range(16, 20):
		tops[v.column_top_at_tile(_spot(i))] = true
	assert_eq(tops.keys(), [2.0 + 21.0 * STEP], "a roof lies on the wall's top row")
	_free_world(w)

func _test_cells_border() -> void:
	var w := _world()
	var i := 0
	for piece: String in ["block", "wall", "doorway", "floor"]:
		for rotation in 4:
			var tile := Vector2i(64 if i % 2 == 0 else 63, 3 + i * 3 if i < 8 else 5 + (i - 8) * 7)
			if i == 8:
				_free_world(w)
				w = _world()
			assert_eq(_click(w, _placer(piece, rotation), _aim(w["v"], tile), "%s turned %d over the border" % [piece, rotation]), "", "placed")
			i += 1
	var cells: Array = _placer("floor", 0).ask(w["v"], _aim(w["v"], Vector2i(64, 60)))["cells"]
	var chunks := {}
	for sp: Array in cells:
		chunks[w["v"]._tile_to_chunk(sp[0])] = true
	assert_eq(chunks.size(), 2, "the pieces lie in both chunks")
	_free_world(w)

func _test_fill_and_align() -> void:
	# Ground 0.25 m higher from x = 20 on.
	var w := _world(func(t: Vector2i) -> float: return 2.25 if t.x >= 20 else 2.0)
	var v: VoxelSlice = w["v"]
	assert_eq(_click(w, _placer("wall", 0), _aim(v, Vector2i(20, 10)), "a wall over the step"), "", "stands")
	for x in range(18, 22):
		var runs := v.get_runs_at_tile(Vector2i(x, 10))
		assert_eq(runs.size(), 2, "column %d: ground and wall, no gap" % x)
		assert_true(is_equal_approx(float(runs[-1]["top"]), 2.25 + 20.0 * STEP), "with a level top")
	assert_eq(_click(w, _placer("wall", 0), _aim(v, Vector2i(16, 10)), "a wall beside it on the low ground"), "", "stands")
	assert_true(is_equal_approx(v.column_top_at_tile(Vector2i(16, 10)), 2.25 + 20.0 * STEP), "its top lines up with its neighbour's, so a roof lies on both")
	_free_world(w)
	var cliff := _world(func(t: Vector2i) -> float: return 6.0 if t.x >= 20 else 2.0)
	assert_eq(_click(cliff, _placer("wall", 0), _aim(cliff["v"], Vector2i(20, 10)), "a wall over a cliff"), "too_uneven", "past its fill it is refused")
	_free_world(cliff)

# --- the refusals ------------------------------------------------------------------------------

func _logs(w: Dictionary) -> int:
	return int(w["inv"].get_item_count(WOOD)) * VoxelDig.slabs_per_item(WOOD) + int(w["v"]._edit._dig.loose_credit("").get(WOOD, 0))

func _test_refusals() -> void:
	var w := _world()
	var v: VoxelSlice = w["v"]
	var place: BuildPlacement = v._edit._place
	var seen := {}
	# One refused placement each: the ghost's answer, then the host's, the pack unchanged.
	var refuse := func(want: String, pl: BuildPlacer, aim: Dictionary) -> void:
		var had := _logs(w)
		if want == "build_required" or want == "no_block_selected":   # no hammer or no block: the click is not a building click
			assert_eq(str(pl.ask(v, aim)["reason"]), want, "the ghost says %s" % want)
			var told: Array = []
			var on := func(_p: String, _a: String, _ok: bool, reason: String) -> void: told.append(reason)
			GameBus.structure_resolved.connect(on)
			assert_false(v.place_block(aim["position"], aim["normal"]), "the host refuses a slab")
			assert_false(place.place_piece("wall", Vector2i(10, 10), 16, 0, ""), "and a wall")
			GameBus.structure_resolved.disconnect(on)
			assert_eq(told, [want, want], "for %s" % want)
		else:
			assert_eq(_click(w, pl, aim, want), want, "refused for %s" % want)
		assert_eq(_logs(w), had, "%s: nothing is spent" % want)
		seen[want] = true
	var ground := _aim(v, Vector2i(10, 10))
	w["hand"]["item"] = ""
	refuse.call("build_required", _placer("block", 0), ground)
	refuse.call("build_required", _placer("wall", 0), ground)
	w["hand"]["item"] = "StoneHammer"
	v.set_place_material("")
	refuse.call("no_block_selected", _placer("block", 0), ground)
	v.set_place_material(WOOD)
	assert_eq(_click(w, _placer("wall", 0), ground, "a wall"), "", "a wall stands")
	refuse.call("cell_solid", _placer("wall", 1), _aim(v, Vector2i(10, 11)))
	refuse.call("cell_solid", _placer("block", 0), { "position": Vector3(5.25, 3.0, 5.0), "normal": Vector3(0, 0, 1), "exact": {} })
	refuse.call("roof_needs_wall", _placer("roof", 0), _aim(v, Vector2i(30, 30)))
	# In the air: no face is there to aim at, so the anchor is asked for as a client could.
	assert_eq(str(place.piece_answer("floor", Vector2i(30, 30), 60, 0, WOOD, "")["reason"]), "floating", "a floor in the air")
	assert_false(place.place_piece("floor", Vector2i(30, 30), 60, 0, ""), "is refused by the host")
	seen["floating"] = true
	assert_eq(str(place.piece_answer("wall", Vector2i(30, 30), 60, 0, WOOD, "")["reason"]), "too_uneven", "and a wall in the air has no ground in reach")
	seen["too_uneven"] = true
	var top := BuildPieces.steps_of(VoxelConsts.build_ceiling())
	assert_eq(str(place.piece_answer("floor", Vector2i(30, 30), top, 0, WOOD, "")["reason"]), "build_ceiling", "above the ceiling")
	assert_false(place.place_piece("floor", Vector2i(30, 30), top, 0, ""), "is refused by the host")
	assert_eq(str(place.block_answer(Vector3(15.2, VoxelConsts.build_ceiling(), 15.2), Vector3(1, 0, 0), WOOD, "")["reason"]), "build_ceiling", "a slab too")
	seen["build_ceiling"] = true
	for bad: Array in [["tower", 0, "unknown_piece"], ["wall", 4, "bad_rotation"], ["wall", -1, "bad_rotation"]]:
		assert_eq(str(place.piece_answer(bad[0], Vector2i(30, 30), 16, bad[1], WOOD, "")["reason"]), bad[2], "%s %d" % [bad[0], bad[1]])
		assert_false(place.place_piece(bad[0], Vector2i(30, 30), 16, bad[1], ""), "and the host places none")
		seen[bad[2]] = true
	w["inv"].replace_contents({ "StoneHammer": 1, WOOD: 9 })   # 72 slabs: a wall takes 80
	refuse.call("not_enough_blocks", _placer("wall", 0), _aim(v, Vector2i(40, 40)))
	assert_eq(_click(w, _placer("block", 0), _aim(v, Vector2i(40, 40)), "a slab"), "", "a slab still goes")
	var catalog: Dictionary = I18nScript.parse_csv("res://locale/ui.csv")["catalog"]
	for reason: String in ["no_block_selected", "not_enough_blocks", "cell_solid", "build_ceiling", "closed_site", "too_uneven", "floating",
			"roof_needs_wall", "unknown_piece", "bad_rotation", "out_of_reach", "rate_limited", "build_required", "newcomer_ground",
			"not_owner", "foreign_circle", "structures_full", "too_many_floors", "overhang_too_far", "span_too_long", "too_slender"]:
		assert_true(StructureSlice.REASONS.has(reason), "%s is a structure reason" % reason)
		for locale in ["en", "pt_BR"]:
			assert_true(str((catalog.get(locale, {}) as Dictionary).get("structure.refused." + reason, "")) != "", "%s has a line in %s" % [reason, locale])
	assert_true(seen.size() >= 10, "every rule above was met (%s)" % str(seen.keys()))
	_free_world(w)

func _test_all_or_nothing() -> void:
	var w := _world()
	var v: VoxelSlice = w["v"]
	# A slab of stone where the wall's very last cell goes: its top corner, 2.375 m up.
	var spans: Array = _placer("wall", 0).ask(v, _aim(v, Vector2i(20, 20)))["cells"]
	var last: Array = spans[-1]
	var k := int(last[1]) + int(last[2]) - 1
	v._append_edit(last[0], { "op": "add", "bottom": float(k) * STEP, "top": float(k + 1) * STEP, "material": "Ashite" })
	var had := _logs(w)
	var cells: int = w["st"].cell_count()
	assert_eq(_click(w, _placer("wall", 0), _aim(v, Vector2i(20, 20)), "a wall with one cell taken"), "cell_solid", "refused")
	assert_eq(_logs(w), had, "nothing is spent")
	assert_eq(w["st"].cell_count(), cells, "and nothing is indexed")
	for sp: Array in spans.slice(0, spans.size() - 1):
		assert_true(is_equal_approx(v.column_top_at_tile(sp[0]), 2.0), "no column of it is left")
	_free_world(w)

func _test_index_refusals() -> void:
	var w := _world()
	var v: VoxelSlice = w["v"]
	var st: StructureSlice = w["st"]
	w["reg"].ensure_player("p2")
	var theirs := st.plan_piece("p2", _index_cells(v, "wall", Vector2i(20, 20)), WOOD)
	assert_eq(str(theirs["verdict"]), "new", "someone else's wall")
	assert_true(st.commit_piece(theirs) != 0, "is indexed whole")
	assert_eq(st.cell_count(), 80, "eighty slabs in one structure")
	assert_eq(st.count(), 1, "one")
	assert_eq(_click(w, _placer("wall", 1), _aim(v, Vector2i(22, 23)), "a wall touching it"), "not_owner", "nobody else builds onto it")
	# What the wood can carry: a floor hung further than 16 tiles from its wall, floor by floor.
	assert_eq(_click(w, _placer("wall", 0), _aim(v, Vector2i(40, 10)), "a wall"), "", "a wall")
	var at := Vector2i(40, 10)
	var seen: Array = []
	for i in 5:
		seen.append(str(v._edit._place.piece_answer("floor", at + Vector2i(0, 3 + 4 * i), 30, 0, WOOD, "")["reason"]))
		v._edit._place.place_piece("floor", at + Vector2i(0, 3 + 4 * i), 30, 0, "")
	assert_eq(seen, ["", "", "", "", "overhang_too_far"], "four floors out from the wall hold, the fifth is refused whole")
	assert_true(st._trial.is_empty(), "planning leaves nothing behind")
	_free_world(w)

func _index_cells(v: VoxelSlice, piece: String, tile: Vector2i) -> Array:
	var out: Array = []
	for sp: Array in BuildPieces.spans(BuildPieces.piece(piece), tile, 16, 0, v.get_runs_at_tile)["spans"]:
		for i in int(sp[2]):
			out.append({ "tile": sp[0], "bottom": float(int(sp[1]) + i) * STEP, "supported": i == 0, "ground_mm": 1 << 40 })
	return out

# --- the shelter ---------------------------------------------------------------------------------

func _test_shelter_cost() -> void:
	var w := _world(func(_t: Vector2i) -> float: return 2.0, 40)
	var v: VoxelSlice = w["v"]
	var bed := Vector3(16.25, 2.0, 16.25)   # tile 32, 32
	var need: Dictionary = GameData.WORLD_SYSTEMS["BuildPieces"].get("shelter")
	assert_eq(int(need["maxItems"]), 40, "the fabric's price for the first shelter")
	for wall: Array in [[0, Vector2i(33, 29)], [1, Vector2i(35, 33)], [1, Vector2i(30, 33)]]:
		assert_false(ShelterRule.is_sheltered(bed, v.get_runs_at_tile), "not sheltered yet")
		assert_eq(_click(w, _placer("wall", wall[0]), _aim(v, wall[1]), "a wall at %s" % str(wall[1])), "", "a wall")
	assert_eq(_click(w, _placer("roof", 0), _aim(v, Vector2i(33, 29), Vector3(0, 0, 1), 3.5), "the roof, aimed at the back wall from inside"), "", "a roof")
	assert_true(ShelterRule.is_sheltered(bed, v.get_runs_at_tile), "three walls and a roof shelter the bed")
	var slabs := _built(v, Vector2i(32, 32), 12).size()
	var spent := 40 * 8 - _logs(w)
	assert_eq(spent, slabs, "each slab costs its share of a log")
	assert_true(40 - int(w["inv"].get_item_count(WOOD)) <= 40, "at most 40 logs")
	assert_true(slabs <= 40 * 8 and slabs == 256, "32 logs of wood in all")
	# Taken down slab by slab at the top Building level, by the player who built it.
	w["reg"].add_skill_xp("host", "Building", 10000000)
	w["inv"].add_item("StoneAxe", 200)
	w["hand"]["item"] = "StoneAxe"
	var left := _built(v, Vector2i(32, 32), 12)
	var guard := 0
	while not left.is_empty() and guard < 600:
		guard += 1
		var c: Array = left.keys()[0]
		for other: Array in left:
			if int(other[2]) > int(c[2]):
				c = other
		v.mine_block(Vector3((float(c[0]) + 0.5) * TILE, float(int(c[2]) + 1) * STEP, (float(c[1]) + 0.5) * TILE), Vector3.UP)
		left = _built(v, Vector2i(32, 32), 12)
	assert_true(left.is_empty(), "the whole shelter comes down (%d slabs left)" % left.size())
	assert_true(_logs(w) <= 40 * 8, "building and taking down never gives more than was paid (%d of %d slabs)" % [_logs(w), 40 * 8])
	assert_true(_logs(w) > 40 * 8 - spent, "and gives something back at the top level")
	_free_world(w)

# --- what a client may ask ---------------------------------------------------------------------------

## A host with one peer (4, player p4) standing at `at`, its pack holding a hammer and logs, a log box selected.
func _peer_world() -> Dictionary:
	var w := _world()
	w["reg"].ensure_player("p4")
	var inv: Node = w["reg"].get_inventory("p4")
	inv._max_weight = 1.0e9
	inv.add_item("StoneHammer", 1)
	inv.add_item(WOOD, 100)
	_rig_hand(inv, "StoneHammer")
	var net := NetworkingSlice.new()
	add_child(net)
	net.player_registry = w["reg"]
	net._role = NetworkingSlice.Role.HOST
	net.set_player_id(4, "p4")
	net._last_known_states[4] = Vector3(16, 3, 16)
	w["net"] = net
	w["pinv"] = inv
	w["selected"] = { "p4": WOOD }
	w["v"]._edit._place.selected_block = func(pid: String) -> String: return str(w["selected"].get(pid, ""))
	return w

func _free_peer_world(w: Dictionary) -> void:
	w["net"].free()
	_free_world(w)

func _intent(tile: Vector2i, text: String, k: int = 16, extra: Dictionary = {}) -> Dictionary:
	var at := BuildPlacement.anchor_exact(tile, k)
	var out := { "type": "block_edit_intent", "action": "piece", "normal": [0.0, 1.0, 0.0], "material": text, "edit_seq": 7,
		"pk": BuildPlacer.WorldPos.pos_to_packet_text(at) }
	out.merge(extra, true)
	return out

func _test_host_validates() -> void:
	var w := _peer_world()
	var v: VoxelSlice = w["v"]
	var clock := { "ms": 10000 }
	v._edit._place.clock_msec = func() -> int: return clock["ms"]
	var told: Array = []
	var on := func(pid: String, _a: String, ok: bool, reason: String) -> void: told.append([pid, ok, reason])
	GameBus.structure_resolved.connect(on)
	var ask := func(p: Dictionary) -> int:
		var had: int = w["st"].cell_count()
		w["net"]._m2._route_c2h(4, p)
		return w["st"].cell_count() - had
	assert_eq(ask.call(_intent(Vector2i(30, 30), "wall|1")), 80, "a wall in reach is built whole")
	assert_eq(told, [], "and refused by nobody")
	for bad: Array in [["tower|0", "unknown_piece"], ["wall|4", "unknown_piece"], ["wall|-1", "unknown_piece"], ["wall", "unknown_piece"], ["wall|1|Steel", "unknown_piece"]]:
		clock["ms"] += 1000
		assert_eq(ask.call(_intent(Vector2i(40, 30), bad[0])), 0, "\"%s\" places nothing" % bad[0])
		assert_eq(told.pop_back(), ["p4", false, bad[1]], "and is refused")
	clock["ms"] += 1000
	assert_eq(ask.call(_intent(Vector2i(400, 30), "wall|1")), 0, "an anchor 180 m away places nothing")
	assert_eq(told.pop_back(), ["p4", false, "out_of_reach"], "and is refused for its reach")
	assert_eq(ask.call(_intent(Vector2i(40, 30), "floor|0")), 16, "a floor")
	clock["ms"] += BuildPieces.min_gap_ms() - 1
	assert_eq(ask.call(_intent(Vector2i(50, 30), "floor|0")), 0, "a second one too soon places nothing")
	assert_eq(told.pop_back(), ["p4", false, "rate_limited"], "and is refused for its pace")
	clock["ms"] += 1
	assert_eq(ask.call(_intent(Vector2i(50, 30), "floor|0")), 16, "at the fabric's pace it goes")
	GameBus.structure_resolved.disconnect(on)
	_free_peer_world(w)

func _test_material_is_hosts() -> void:
	var w := _peer_world()
	w["inv"].add_item("Steel", 500)
	w["net"]._m2._route_c2h(4, _intent(Vector2i(30, 30), "floor|0", 16, { "piece_material": "Steel", "cells": [[1, 2, 3]], "player_id": "host" }))
	var got := _built(w["v"], Vector2i(30, 30))
	assert_eq(got.size(), 16, "the floor")
	assert_eq(got.values().count(WOOD), 16, "is of the block the host knows is selected")
	assert_eq(int(w["pinv"].get_item_count(WOOD)), 98, "and its own pack paid: 16 slabs, two logs")
	w["selected"].erase("p4")
	w["v"]._edit._place._last_ms.clear()
	w["net"]._m2._route_c2h(4, _intent(Vector2i(40, 30), "floor|0"))
	assert_true(_built(w["v"], Vector2i(44, 30), 4).is_empty(), "with no block selected nothing is built, whatever the host has selected")
	_free_peer_world(w)

func _test_wire_bounds() -> void:
	var good := BuildPlacement.encode(WOOD, Vector2i(5, 6), [[Vector2i(5, 6), 16, 20], [Vector2i(6, 6), 15, 21]])
	var w := BuildPlacement.decode(good)
	assert_eq([w.get("material"), w.get("tile"), w.get("cells")], [WOOD, Vector2i(5, 6), [[Vector2i(5, 6), 16, 20], [Vector2i(6, 6), 15, 21]]], "a piece survives the wire")
	for bad: String in ["", WOOD, WOOD + "|5,6", WOOD + "|5,6|", "Nothing|5,6|0,0,16,1", WOOD + "|5|0,0,16,1", WOOD + "|5,6|0,0,16", WOOD + "|5,6|0,0,16,0",
			WOOD + "|5,6|0,0,16,-3", WOOD + "|5,6|9,0,16,1", WOOD + "|5,6|0,0,16,129", WOOD + "|5,6|0,0,99999999,1", WOOD + "|5,6|0,0,x,1",
			WOOD + "|5,6|" + ";".join(range(129).map(func(_i: int) -> String: return "0,0,16,1"))]:
		assert_true(BuildPlacement.decode(bad).is_empty(), "refused: %s" % bad.left(40))
	var v := _make_voxel()
	v.is_authoritative = false
	v.apply_block_change("piece", Vector3(200.0, 2.0, 3.25), Vector3.UP, good)
	assert_true(_built(v, Vector2i(5, 6)).is_empty(), "a piece that is not where its message says is dropped")
	v.apply_block_change("piece", BuildPlacement.anchor_pos(Vector2i(5, 6), 16), Vector3.UP, good)
	assert_eq(_built(v, Vector2i(5, 6)).size(), 41, "a good one is applied")
	v.free()

func _test_prediction() -> void:
	var w := _world(func(_t: Vector2i) -> float: return 2.0, 10)
	var v: VoxelSlice = w["v"]
	v.structures = null
	v.is_authoritative = false
	var sent: Array = []
	var on := func(action: String, pos: Vector3, _n: Vector3, mat: String, _e: Dictionary, seq: int) -> void: sent.append([action, pos, mat, seq])
	GameBus.block_edit_intent.connect(on)
	var ghost := _placer("wall", 0).ask(v, _aim(v, Vector2i(20, 20)))
	assert_true(_placer("wall", 0).click(v, w["inv"], _aim(v, Vector2i(20, 20))), "the click")
	assert_eq([sent[0][0], sent[0][2]], ["piece", "wall|0"], "sends a piece and a rotation, no cells and no material")
	assert_true(int(sent[0][3]) > 0, "predicted")
	assert_eq(_built(v, Vector2i(20, 20)), _cells(ghost["cells"]), "the whole wall is there at once")
	assert_eq(v._predict.pending_places(WOOD), 80, "its slabs are spoken for")
	assert_eq(str(_placer("block", 0).ask(v, _aim(v, Vector2i(40, 40)))["reason"]), "not_enough_blocks", "so the ten logs are not offered twice")
	v._predict.on_acked(int(sent[0][3]), false, { "reason": "refused" })
	assert_true(_built(v, Vector2i(20, 20)).is_empty(), "a refusal takes the whole wall out")
	assert_true(v._edits.is_empty(), "and leaves no trace in the edit log")
	# Confirmed: the host's cells, once.
	_placer("wall", 0).click(v, w["inv"], _aim(v, Vector2i(20, 20)))
	var span := BuildPlacement.span_of(ghost["cells"])
	v._predict.on_acked(int(sent[1][3]), true, span)
	v._on_block_changed("piece", sent[1][1], Vector3.UP, BuildPlacement.encode(WOOD, ghost["tile"], ghost["cells"]))
	assert_eq(_built(v, Vector2i(20, 20)), _cells(ghost["cells"]), "a confirmed wall stays")
	assert_eq([v._predict.pending_count(), v._predict.mismatches], [0, 0], "as predicted")
	# A host whose ground differs: its cells win.
	_placer("floor", 0).click(v, w["inv"], _aim(v, Vector2i(40, 40)))
	var host_cells: Array = [[Vector2i(40, 40), 17, 1], [Vector2i(41, 40), 17, 1]]
	v._predict.on_acked(int(sent[2][3]), true, BuildPlacement.span_of(host_cells))
	v._on_block_changed("piece", sent[2][1], Vector3.UP, BuildPlacement.encode(WOOD, Vector2i(40, 40), host_cells))
	assert_eq(_built(v, Vector2i(40, 40)), _cells(host_cells), "the host's cells replace the predicted ones")
	GameBus.block_edit_intent.disconnect(on)
	_free_world(w)
