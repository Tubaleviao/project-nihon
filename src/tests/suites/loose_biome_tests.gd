extends "res://src/tests/test_support.gd"
## Phase 318 — loose stones and branches by biome, near trees, at new spots each regrowth.

const LooseItemSlice := preload("res://src/world/loose_item_slice.gd")
const LooseTable := preload("res://src/world/loose_table.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const TreeSliceScript := preload("res://src/world/tree_slice.gd")

const SEED := 7

## A terrain stub whose biome is forest east of `split` and desert west of it.
class SplitBiomeStub extends Node:
	var split := 0.0
	func get_biome_at(xz: Vector2) -> String:
		return "TemperateForest" if xz.x > split else "Desert"

func register() -> void:
	_run_test("loose biome: a desert has no stones, and branches only beside a tree", _test_desert)
	_run_test("loose biome: in a forest branches outnumber stones and each lies within the radius of a tree", _test_forest)
	_run_test("loose biome: twenty regrowths of a tile never share a spot, and the generation survives save and load", _test_regrow)
	_run_test("loose biome: a regrown tile moves to a new generation that holds an item, and a client adopts it", _test_tick_gen)
	_run_test("loose biome: a sparse biome's tile still regrows to a generation that holds an item", _test_sparse_regrow)
	_run_test("loose biome: a full generation table evicts the oldest tile, not the newest", _test_gens_full)
	_run_test("loose biome #844: a full table with an empty order queue still evicts, never passing the cap", _test_gens_full_no_queue_844)
	_run_test("loose biome: a stone keeps its kind and spot whether or not a tree stands near", _test_kind_stable)
	_run_test("loose biome: the newcomer grounds yield a stone near the centre, and a branch only where the chunk grows trees", _test_newcomer)
	_run_test("loose biome: every biome that grows trees has a TREES_BY_BIOME species entry to grow them", _test_tree_biomes)
	_run_test("loose biome: an item whose jittered spot lies across a biome border takes the biome of that spot", _test_border_biome)

func _ground_tiles() -> Array:
	var h := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, h)
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	return [floori(c.x / LooseItemSlice.TILE), floori(c.y / LooseItemSlice.TILE)]

func _items(biome: String, near: Callable, n: int) -> Array:
	var t := _ground_tiles()
	var out: Array = []
	for dx in range(-n, n):
		for dz in range(-n, n):
			var it := LooseItemSlice.placed_item(SEED, t[0] + dx, t[1] + dz, 0, biome, near)
			if not it.is_empty():
				out.append(it)
	return out

func _test_desert() -> void:
	var none := func(_xz: Vector2) -> bool: return false
	var all := func(_xz: Vector2) -> bool: return true
	assert_eq(_items("Desert", none, 80).size(), 0, "no stones or branches away from a dry tree")
	var near := _items("Desert", all, 80)
	assert_true(near.size() > 0, "branches lie beside a dry tree")
	for it in near:
		assert_eq(it["kind"], StoneTools.BRANCH, "only branches in the desert")

func _test_forest() -> void:
	var tree_at := Vector2(0, 0)
	var radius := LooseTable.branch_radius()
	var near := func(xz: Vector2) -> bool: return xz.distance_to(tree_at) <= radius
	var t := _ground_tiles()
	var all := func(_xz: Vector2) -> bool: return true
	var branches := 0
	var stones := 0
	for it in _items("TemperateForest", all, 80):
		if it["kind"] == StoneTools.BRANCH:
			branches += 1
		else:
			stones += 1
	assert_true(branches > stones, "branches outnumber stones in a forest (%d vs %d)" % [branches, stones])
	# with one tree only, every branch drawn lies within the radius of it
	var centre := Vector2((t[0] + 0.5) * LooseItemSlice.TILE, (t[1] + 0.5) * LooseItemSlice.TILE)
	tree_at = centre
	for it in _items("TemperateForest", near, 80):
		if it["kind"] == StoneTools.BRANCH:
			assert_true((it["xz"] as Vector2).distance_to(tree_at) <= radius, "a branch lies within the tree radius")

func _test_regrow() -> void:
	var all := func(_xz: Vector2) -> bool: return true
	var t := _ground_tiles()
	var found := Vector2i(-1, -1)
	for dx in range(-60, 60):
		for dz in range(-60, 60):
			if not LooseItemSlice.placed_item(SEED, t[0] + dx, t[1] + dz, 0, "TemperateForest", all).is_empty():
				found = Vector2i(t[0] + dx, t[1] + dz)
				break
		if found.x != -1:
			break
	assert_true(found.x != -1, "a tile holds an item")
	var seen := {}
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	var id := LooseItemSlice.tile_id(found.x, found.y)
	for i in 21:
		var it := LooseItemSlice.placed_item(SEED, found.x, found.y, i, "TemperateForest", all)
		if it.is_empty():
			continue
		var key := str(it["jitter"])
		assert_false(seen.has(key), "generation %d reuses no spot" % i)
		seen[key] = true
	assert_true(seen.size() >= 3, "some generations hold an item (%d)" % seen.size())
	l._gens[id] = 5
	var saved := l.gens_data()
	var l2 := LooseItemSlice.new()
	l2.load_gens(saved)
	assert_eq(l2.gens_data(), { id: 5 }, "the generation survives a save and load")
	l2.load_gens({ "bad": 3, id: -1 })
	assert_eq(l2.gens_data(), {}, "malformed or non-positive entries are dropped")
	l.free()
	l2.free()

func _test_kind_stable() -> void:
	var all := func(_xz: Vector2) -> bool: return true
	var none := func(_xz: Vector2) -> bool: return false
	var t := _ground_tiles()
	var stones := 0
	for dx in range(-60, 60):
		for dz in range(-60, 60):
			var a := LooseItemSlice.placed_item(SEED, t[0] + dx, t[1] + dz, 0, "TemperateForest", all)
			var b := LooseItemSlice.placed_item(SEED, t[0] + dx, t[1] + dz, 0, "TemperateForest", none)
			if a.is_empty():
				assert_true(b.is_empty(), "no item with trees means none without")
			elif a["kind"] == StoneTools.LOOSE_STONE:
				stones += 1
				assert_eq(b, a, "a stone does not depend on trees")
			else:
				assert_true(b.is_empty(), "a branch with no tree beside it is no item, not a stone")
	assert_true(stones > 0, "the sample holds stones")

func _test_newcomer() -> void:
	var h := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, h)
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var reach := float(NewcomerGrounds.rule()["spawnRadiusMetres"])
	var kinds := {}
	var n := int(reach / LooseItemSlice.TILE)
	var tx0 := floori(c.x / LooseItemSlice.TILE)
	var tz0 := floori(c.y / LooseItemSlice.TILE)
	# The real tree check (#836: the tree slice's pure per-chunk roll): a branch lies only in a chunk that grows trees.
	var ts := TreeSliceScript.new()
	var l := LooseItemSlice.new()
	l.tree_slice = ts
	var tree_near: Callable = l._tree_near
	for dx in range(-n, n):
		for dz in range(-n, n):
			var it := LooseItemSlice.placed_item(SEED, tx0 + dx, tz0 + dz, 0, "TemperateForest", tree_near)
			if not it.is_empty() and (it["xz"] as Vector2).distance_to(c) <= reach:
				kinds[it["kind"]] = true
				if it["kind"] == StoneTools.BRANCH:
					var xz: Vector2 = it["xz"]
					var chunk := Vector2i(floori(xz.x / TerrainSlice.CHUNK_METERS), floori(xz.y / TerrainSlice.CHUNK_METERS))
					assert_true(ts.tree_count_for(chunk, "") > 0, "a branch only in a chunk that grows trees")
	assert_true(kinds.has(StoneTools.LOOSE_STONE), "a stone lies near a newcomer centre")
	l.free()
	ts.free()

## #834 — a biome that grows trees (treeDensity > 0) must have a `TreeSlice.TREES_BY_BIOME` species, or it stays bare at runtime.
func _test_tree_biomes() -> void:
	var with_trees := 0
	for key in GameData.BIOMES:
		var b: Variant = GameData.BIOMES[key]
		var density: Variant = b.get("treeDensity")
		if density == null or float(density) <= 0.0:
			continue
		with_trees += 1
		assert_true(TreeSliceScript.TREES_BY_BIOME.has(key), "%s grows trees (treeDensity %s), so it needs a TREES_BY_BIOME entry" % [key, str(density)])
	assert_true(with_trees > 0, "some biome grows trees (%d)" % with_trees)

## #836 — the biome border runs between the tile centre and the jittered item, so only the jittered spot is forest.
func _test_border_biome() -> void:
	# Near the origin: Vector2 is float32, so a tile far out (the newcomer ground is ~1.7e7 m away) loses the jitter.
	var all := func(_xz: Vector2) -> bool: return true
	var half := LooseItemSlice.TILE * 0.5
	var stub := SplitBiomeStub.new()
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.terrain_slice = stub
	var checked := false
	for dx in range(-60, 60):
		for dz in range(-60, 60):
			if checked:
				break
			var tx: int = dx
			var tz: int = dz
			var jit := LooseItemSlice.jitter_of(SEED, tx, tz, 0)
			if jit.x <= half:
				continue
			# the centre (origin + half) is desert, the jittered spot (origin + jit.x) forest
			stub.split = float(tx) * LooseItemSlice.TILE + (half + jit.x) * 0.5
			var forest := LooseItemSlice.placed_item(SEED, tx, tz, 0, "TemperateForest", all)
			var desert := LooseItemSlice.placed_item(SEED, tx, tz, 0, "Desert", all)
			if forest.is_empty() or forest == desert:
				continue
			assert_eq(l._item_now(SEED, tx, tz), forest, "the item takes the biome of its jittered spot, not the centre's")
			checked = true
		if checked:
			break
	assert_true(checked, "found a tile whose jittered spot lies across the border")
	l.free()
	stub.free()

func _test_tick_gen() -> void:
	var t := _ground_tiles()
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	var id := ""
	for dx in range(-60, 60):
		if id != "":
			break
		for dz in range(-60, 60):
			var it := l._item_now(SEED, t[0] + dx, t[1] + dz)
			if not it.is_empty():
				id = str(it["id"])
				break
	assert_true(id != "", "a tile holds an item")
	l._taken[id] = -1.0
	l.tick()
	assert_false(l.is_taken(id), "the item regrew")
	var g := int(l.gens_data().get(id, 0))
	assert_true(g > 0, "the tile moved to a later generation (%d)" % g)
	var tile: Vector2i = LooseItemSlice.parse_id(id)
	assert_false(l._item_now(SEED, tile.x, tile.y).is_empty(), "the new generation holds an item")
	var c := LooseItemSlice.new()
	c.is_authoritative = false
	c._drawn_from = Vector2(1.0, 1.0)
	c.apply_gen(id, g)
	assert_eq(c.gens_data(), l.gens_data(), "a client adopts the host's generation")
	assert_false(is_finite(c._drawn_from.x), "an applied generation marks the drawn items for a redraw")
	c.apply_gen("bad", 3)
	c.apply_gen(id, "x")
	assert_eq(c.gens_data().size(), 1, "malformed generation messages are ignored")
	l.free()
	c.free()

func _test_gens_full() -> void:
	var l := LooseItemSlice.new()
	for i in range(LooseItemSlice.MAX_GENS):
		l._set_gen("%d:0" % i, 1)
	assert_eq(l.gens_data().size(), LooseItemSlice.MAX_GENS, "the table is full")
	assert_eq(l._set_gen("-5:-5", 2), "0:0", "the forgotten tile is reported so the host can tell clients")
	assert_eq(l._set_gen("-5:-5", 3), "", "an update of a held tile forgets nothing")
	l._set_gen("-5:-5", 2)
	var d := l.gens_data()
	assert_eq(d.size(), LooseItemSlice.MAX_GENS, "the table stays at the cap")
	assert_eq(int(d.get("-5:-5", 0)), 2, "the newest tile keeps its generation")
	assert_false(d.has("0:0"), "the oldest tile was evicted")
	l.free()

func _test_gens_full_no_queue_844() -> void:
	var l := LooseItemSlice.new()
	for i in range(LooseItemSlice.MAX_GENS):
		l._set_gen("%d:0" % i, 1)
	l._gen_order = []   # the order queue lost track of the stored tiles
	l._gen_head = 0
	var forgotten := l._set_gen("-7:-7", 2)
	assert_true(forgotten != "" and forgotten != "-7:-7", "a stored tile is forgotten")
	assert_eq(l.gens_data().size(), LooseItemSlice.MAX_GENS, "the table stays at the cap")
	assert_eq(int(l.gens_data().get("-7:-7", 0)), 2, "the newest tile is kept")
	l._set_gen("-8:-8", 2)
	assert_eq(l.gens_data().size(), LooseItemSlice.MAX_GENS, "and stays there for the next one (the newest is queued)")
	l.free()

func _test_sparse_regrow() -> void:
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	var all := func(_xz: Vector2) -> bool: return true
	# Far from the grounds the density is the low outside value; the next generation must still hold an item.
	var found := 0
	for tx in range(5000, 5600):
		if LooseItemSlice.placed_item(SEED, tx, 5000, 0, "", all).is_empty():
			continue
		var g := l._next_gen(LooseItemSlice.tile_id(tx, 5000))
		assert_true(g > 0, "the generation advanced")
		assert_false(LooseItemSlice.placed_item(SEED, tx, 5000, g, "", all).is_empty(), "the next generation holds an item")
		found += 1
		if found >= 5:
			break
	assert_true(found > 0, "sampled some tiles")
	l.free()
