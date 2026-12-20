extends "res://src/tests/test_support.gd"
## Phase 278 — loose stones and branches draw with their own item models, a yaw/scale jitter and variants.

const LooseItemSlice := preload("res://src/world/loose_item_slice.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const TreeSliceScript := preload("res://src/world/tree_slice.gd")
const LooseTable := preload("res://src/world/loose_table.gd")

const ChunkSurfaceScript := preload("res://src/terrain/chunk_surface.gd")

const SEED := 7

func register() -> void:
	_run_test("loose items: one multimesh per kind present, with the kind's model mesh and no box", _test_model_meshes)
	_run_test("loose items: a missing model key falls back to a box with a vertex-colour material", _test_fallback)
	_run_test("loose items: the same tile gives the same yaw, scale and variant, within bounds", _test_look_deterministic)
	_run_test("loose items: Phase 354 every loose kind has a fabric base scale above 1 that the look applies with the jitter on top", _test_base_scale_354)
	_run_test("loose items: Phase 354 an instance is seated on the lowest ground under its footprint, sunk a little, and re-seated after a dig", _test_seated_354)
	_run_test("loose items: an absent variant key is never picked and every loose kind has placeholder models", _test_variants)
	_run_test("loose items: the tile cache answers as the generator does and drops itself when the height function changes", _test_tile_cache)
	_run_test("loose items: a tree change drops only the cached tiles near its chunk", _test_tile_drop)
	_run_test("loose items: the drawn-height read stops at its budget, asks for a continuation and reads only the missing items (#789)", _test_item_y_budget)
	_run_test("loose items: #801 a continuation calls height_fn at most its budget allows and a redraw without height_fn reads nothing", _test_continue_budget_801)
	_run_test("loose items: #836 a tree in and a tree out in one frame still invalidates the nearby tiles", _test_tree_swap_836)
	_run_test("loose items: #836 host and client agree on a branch whatever trees each has loaded", _test_branch_agree_836)
	_run_test("loose items: #836 a save from before the placement version keeps its taken items taken", _test_old_save_836)
	_run_test("loose items: #786 the draw height follows a moved drawn surface", _test_follows_surface_786)
	_run_test("loose items: #786 a slice removed and added again still redraws on a new mesh", _test_reenter_786)
	_run_test("loose items: the tree version counter moves on a reset and a take reports every chunk", _test_tree_version)
	_run_test("loose items: #914 a drawn centre on the generator's level reads the footprint's ends from the generator", _test_end_reads_914)
	_run_test("loose items: #914 an off-centre model is seated on the ground under its own footprint", _test_off_centre_914)
	_run_test("loose items: #914 every drawn record is full and a continuation reads a full record", _test_records_914)

func _drawn() -> Dictionary:
	var h := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, h)
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.height_fn = h
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var p := Vector3(c.x, 100.0, c.y)
	l.local_position = func() -> Vector3: return p
	add_child(l)
	l.redraw()
	return { "slice": l, "mms": l.drawn_multimeshes() }

func _test_model_meshes() -> void:
	var d := _drawn()
	var l: Node = d["slice"]
	var mms: Dictionary = d["mms"]
	assert_true(mms.size() >= 2, "both kinds are drawn (%d groups)" % mms.size())
	var kinds := {}
	for gk in mms.keys():
		kinds[str(gk).split("#")[0]] = true
		var mm: MultiMesh = mms[gk]
		assert_true(mm.mesh != null and not (mm.mesh is BoxMesh), "%s uses a model mesh, not a box" % gk)
	assert_true(kinds.has(StoneTools.BRANCH) and kinds.has(StoneTools.LOOSE_STONE), "a group for each kind")
	remove_child(l)
	l.free()

func _test_fallback() -> void:
	assert_true(LooseItemSlice.loose_mesh("models/items/NoSuchLoose.glb.raw", "Branch") == null, "an unknown key yields no model")
	var box := LooseItemSlice.fallback_box()
	var mat := box.material as StandardMaterial3D
	assert_true(mat != null and mat.vertex_color_use_as_albedo, "the fallback box shows the per-instance colours")

func _test_look_deterministic() -> void:
	var yaws := {}
	for tx in 60:
		var a := LooseItemSlice.look_at_tile(Vector2i(tx, 5), "Branch", 3)
		var b := LooseItemSlice.look_at_tile(Vector2i(tx, 5), "Branch", 3)
		assert_eq(a, b, "tile %d builds the same look twice" % tx)
		var base := LooseTable.base_scale("Branch")
		assert_true(float(a["scale"]) >= base * 0.85 - 0.0001 and float(a["scale"]) <= base * 1.15 + 0.0001, "scale %.3f in the base %.2f jitter band" % [float(a["scale"]), base])
		assert_true(int(a["variant"]) >= 0 and int(a["variant"]) < 3, "variant in range")
		yaws[snappedf(float(a["yaw"]), 0.01)] = true
	assert_true(yaws.size() > 30, "yaws vary across tiles")

func _test_variants() -> void:
	for kind in LooseItemSlice.KINDS:
		var keys: Array = LooseItemSlice.variant_keys(kind)
		assert_eq(keys[0], AssetOverlay.item_model_key(kind), "%s: base key first" % kind)
		assert_true(AssetOverlay.has_key("meshes", keys[0]), "%s: base model in the manifest" % kind)
		assert_eq(keys.size(), 1 + LooseItemSlice.MAX_VARIANTS, "%s: every variant key has a placeholder" % kind)
		for k in keys:
			assert_true(AssetOverlay.has_key("meshes", k), "%s listed" % k)
			assert_true(FileAccess.file_exists(AssetOverlay.resolve_path(k)), "%s has a file" % k)
		for tx in 100:
			assert_true(int(LooseItemSlice.look_at_tile(Vector2i(tx, 0), kind, keys.size())["variant"]) < keys.size(), "picked variant exists")
	assert_eq(LooseItemSlice.look_at_tile(Vector2i(3, 4), "Branch", 1)["variant"], 0, "one key means variant 0")

## Perf: `items_near` reads a per-tile cache; a second ask returns the same items, a taken item still drops out, and a
## new height function (another world) is not answered from the old one's cache.
func _test_tile_cache() -> void:
	var dry := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, dry)
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.height_fn = dry
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var first: Array = l.items_near(c, 40.0)
	assert_true(first.size() > 0, "items near the ground's centre (%d)" % first.size())
	var expect: Array = []
	for it in first:
		var t: Vector2i = it["tile"]
		expect.append(LooseItemSlice.placed_item(SEED, t.x, t.y, 0, "", l._tree_near))
	assert_eq(first, expect, "each cached item is the generator's item for its tile, with no extra fields")
	assert_eq(l.items_near(c, 40.0), first, "a second ask from the cache gives the same items")
	l._taken[str(first[0]["id"])] = 1.0
	assert_eq(l.items_near(c, 40.0).size(), first.size() - 1, "a taken item drops out of a cached ask")
	l._taken.clear()
	l.height_fn = func(_p: Vector2) -> float: return -1000.0   # all under the sea
	assert_eq(l.items_near(c, 40.0).size(), 0, "a new height function is asked again, not answered from the cache")
	l.free()

## #836: a tree change in one chunk drops the cached tiles near that chunk; a tile far off keeps its entry.
func _test_tile_drop() -> void:
	var dry := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, dry)
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.height_fn = dry
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	l.items_near(c, 40.0)
	var near_tile := Vector2i(floori(c.x / LooseItemSlice.TILE), floori(c.y / LooseItemSlice.TILE))
	var far_tile := Vector2i(100000, 100000)
	l._tile_entry(SEED, far_tile.x, far_tile.y)
	var chunk := Vector2i(floori(c.x / TerrainSlice.CHUNK_METERS), floori(c.y / TerrainSlice.CHUNK_METERS))
	assert_true(l._tile_cache.has(near_tile) and l._tile_cache.has(far_tile), "both tiles are cached")
	l._drop_tiles_near([chunk])
	assert_false(l._tile_cache.has(near_tile), "the tile in the changed chunk is dropped")
	assert_true(l._tile_cache.has(far_tile), "a tile far from the changed chunk keeps its entry")
	l.free()

func _test_tree_version() -> void:
	var ts := TreeSliceScript.new()
	var v0: int = ts.changes.version
	ts.reset_world()
	assert_true(ts.changes.version > v0, "a reset moves the tree version")
	assert_eq(ts.changes.take(), null, "a reset reports every chunk changed")
	assert_eq(ts.changes.take(), [], "a take clears the record")
	ts.free()

## #789 — `_item_y` over budget answers the generator's height, keeps nothing and asks to continue; a continuation
## with budget reads the drawn height once and keeps it.
func _test_item_y_budget() -> void:
	var l := LooseItemSlice.new()
	l.height_fn = func(_p: Vector2) -> float: return 10.0
	var node := Node3D.new()
	node.set_script(preload("res://src/terrain/chunk_surface.gd"))
	l._surfaces = [{ "node": node, "rect": Rect2(-5, -5, 10, 10), "pos": Vector2.ZERO, "y": 0.0 }]
	l._origin = Vector3.ZERO
	l._budget_end_us = 0   # spent
	assert_eq(l._item_y("a", Vector2(1, 1), 0.0), 10.0, "over budget: the generator's height")
	assert_false(l._draw_y.has("a"), "nothing is kept")
	assert_true(l._more_to_read, "a continuation is asked for")
	l._draw_y["b"] = { "xz": Vector2(2, 2), "y": 7.0 }
	assert_eq(l._item_y("b", Vector2(2, 2), 0.0), 7.0, "a kept height is returned without a read")
	# the continuation (with budget) reads only the ids still missing and leaves the kept one alone
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = 3
	l._unread = []
	for i in 3:
		var id: String = ["a", "b", "c"][i]
		l._unread.append([mm, i, id, Vector2(float(i), 1.0), Basis.IDENTITY, 0.0, 0.0, Vector2.ZERO, 0.09, Vector2.ZERO])
	l._more_to_read = true
	l._budget_end_us = 0
	var keys_before := l._draw_y.keys()
	l._continue_reads()   # sets its own fresh budget
	assert_eq(keys_before, ["b"], "only b was kept before")
	assert_true(l._draw_y.has("a") and l._draw_y.has("c"), "the missing ids were read")
	assert_eq(float((l._draw_y["b"] as Dictionary)["y"]), 7.0, "the kept height was not re-read")
	assert_eq(l._draw_y.size(), 3, "nothing else was added")
	assert_false(l._more_to_read, "nothing is left to read")
	assert_true(l._unread.is_empty(), "the unread list is drained")
	node.free()
	l.free()

## #801 — with a spent budget `_continue_reads` never asks `height_fn`; without a `height_fn` it leaves nothing queued.
func _test_continue_budget_801() -> void:
	var calls := [0]
	var l := LooseItemSlice.new()
	l.height_fn = func(_p: Vector2) -> float:
		calls[0] += 1
		return 3.0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = 5
	for i in 5:
		l._unread.append([mm, i, "x%d" % i, Vector2(float(i), 1.0), Basis.IDENTITY, 0.0, 0.0, Vector2.ZERO, 0.09, Vector2.ZERO])
	l.draw_budget_us = -10000000   # already spent when the continuation starts
	l._continue_reads()
	assert_eq(calls[0], 0, "a spent budget asks height_fn for none")
	assert_eq(l._unread.size(), 5, "every item stays queued")
	assert_true(l._more_to_read, "a continuation is still wanted")
	l.height_fn = Callable()
	l._continue_reads()
	assert_false(l._more_to_read, "no height_fn: nothing to continue")
	assert_true(l._unread.is_empty(), "no height_fn: nothing stays queued")
	l.free()

## #786 — removed from the tree and added again, the slice listens to `ground_drawn` again and marks itself stale.
func _test_reenter_786() -> void:
	var l := LooseItemSlice.new()
	l.origin_fn = func() -> Vector3: return Vector3.ZERO
	add_child(l)
	l._connect_ground()
	assert_true(GameBus.ground_drawn.is_connected(l._on_ground_drawn), "connected while in the tree")
	remove_child(l)
	assert_false(GameBus.ground_drawn.is_connected(l._on_ground_drawn), "disconnected on exit")
	l._ground_stale = false
	add_child(l)
	assert_true(GameBus.ground_drawn.is_connected(l._on_ground_drawn), "connected again on re-entry")
	assert_true(l._ground_stale, "re-placed on the next frame")
	remove_child(l)
	l.free()

## #786 — items are drawn on the drawn mesh, and a surface drawn over it (the ground dug or raised) moves them.
func _test_follows_surface_786() -> void:
	var h := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, h)
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.height_fn = h
	l.origin_fn = func() -> Vector3: return Vector3.ZERO
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var p := Vector3(c.x, 100.0, c.y)
	l.local_position = func() -> Vector3: return p
	add_child(l)
	var surfaces: Array = []
	for y in [101.5, 103.0]:
		var s := ChunkSurfaceScript.new()
		var half := 300.0
		var v := PackedVector3Array([Vector3(0, y, 0), Vector3(2 * half, y, 0), Vector3(2 * half, y, 2 * half), Vector3(0, y, 2 * half)])
		var arrays := { "vertices": v, "normals": PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]),
			"colors": PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), "indices": PackedInt32Array([0, 2, 1, 0, 3, 2]) }
		assert_true(s.setup(arrays, null), "the surface took its arrays")
		add_child(s)
		s.position = Vector3(c.x - half, 0.0, c.y - half)
		surfaces.append(s)
		if surfaces.size() == 1:
			l.redraw()
		else:
			l._on_ground_drawn(s)
			l._reread_ground()
		# (headless multimeshes keep no transforms: the kept draw height is what each instance is placed at)
		assert_true(l._draw_y.size() > 0, "items were drawn")
		for id in l._draw_y.keys():
			var ty := float((l._draw_y[id] as Dictionary)["y"])
			assert_true(absf(ty - float(y)) < 0.05, "item %s at %.2f follows the surface at %.1f" % [id, ty, y])
	for s in surfaces:
		s.free()
	remove_child(l)
	l.free()

## #836 — one tree in and one out in a frame leave the count unchanged; the version counter still moves.
func _test_tree_swap_836() -> void:
	var dry := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, dry)
	var ts := TreeSliceScript.new()
	var l := LooseItemSlice.new()
	l.world_seed = SEED
	l.height_fn = dry
	l.tree_slice = ts
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	l.items_near(c, 40.0)
	var near_tile := Vector2i(floori(c.x / LooseItemSlice.TILE), floori(c.y / LooseItemSlice.TILE))
	l._tile_entry(SEED, near_tile.x, near_tile.y)
	assert_true(l._tile_cache.has(near_tile), "the tile is cached")
	l._trees_seen = ts.changes.version
	var chunk := Vector2i(floori(c.x / TerrainSlice.CHUNK_METERS), floori(c.y / TerrainSlice.CHUNK_METERS))
	ts.changes.touch(chunk)   # a tree in ...
	ts.changes.touch(chunk)   # ... and another out: the tree count is what it was
	l._since_trees = LooseItemSlice.TREES_CHECK_S
	l._process(0.0)
	assert_false(l._tile_cache.has(near_tile), "the tile near the changed chunk was dropped")
	l.free()
	ts.free()

## #836 — a branch's existence reads the tree slice's pure per-chunk roll, not the trees each side has streamed in.
func _test_branch_agree_836() -> void:
	var dry := func(_p: Vector2) -> float: return 100.0
	SpawnFinderScript.prime_grounds(SEED, dry)
	var host_trees := TreeSliceScript.new()
	var client_trees := TreeSliceScript.new()
	var host := LooseItemSlice.new()
	var client := LooseItemSlice.new()
	host.tree_slice = host_trees
	client.tree_slice = client_trees
	# the host holds a tree at the spot, the client has none streamed in
	host_trees._trees["t1"] = { "position": Vector3(10.0, 0.0, 10.0) }
	host_trees._by_chunk[Vector2i(0, 0)] = ["t1"]
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var tx0 := floori(c.x / LooseItemSlice.TILE)
	var tz0 := floori(c.y / LooseItemSlice.TILE)
	var branches := 0
	for dx in range(-20, 20):
		for dz in range(-20, 20):
			var a := LooseItemSlice.placed_item(SEED, tx0 + dx, tz0 + dz, 0, "TemperateForest", host._tree_near)
			var b := LooseItemSlice.placed_item(SEED, tx0 + dx, tz0 + dz, 0, "TemperateForest", client._tree_near)
			assert_eq(a, b, "tile %d,%d is the same item on both sides" % [dx, dz])
			if not a.is_empty() and a["kind"] == StoneTools.BRANCH:
				branches += 1
	assert_true(branches > 0, "the sample holds branches (%d)" % branches)
	for n in [host, client, host_trees, client_trees]:
		n.free()

## #836 — a save with no placement version (made before it was recorded) keeps its taken tiles taken.
func _test_old_save_836() -> void:
	var l := LooseItemSlice.new()
	l.is_authoritative = true
	l.render_visuals = false
	var later := l._now() + 1000.0
	l.load_taken({ LooseItemSlice.tile_id(3, 4): later })   # the old save: ids only, no `loosePlacement`
	assert_true(l.is_taken(LooseItemSlice.tile_id(3, 4)), "the tile stays taken until its regrow time")
	assert_eq(l.taken_data().size(), 1, "and is saved again")
	assert_eq(LooseItemSlice.PLACEMENT_VERSION, 3, "the placement version the save records")
	l.free()

func _test_base_scale_354() -> void:
	for kind in LooseItemSlice.KINDS:
		var base := LooseTable.base_scale(kind)
		assert_true(base > 1.0, "%s: a fabric base scale above 1 (%.2f)" % [kind, base])
		for tx in 40:
			var sc := float(LooseItemSlice.look_at_tile(Vector2i(tx, 9), kind, 1)["scale"])
			assert_true(sc >= base * LooseItemSlice.LOOK_SCALE_MIN - 0.0001 and sc <= base * LooseItemSlice.LOOK_SCALE_MAX + 0.0001, "%s tile %d: jitter on top of the base" % [kind, tx])

## Surface heights under a footprint: flat, sloped and stepped. The instance's lowest point is never above the
## lowest ground sample under its two ends and never buried more than SEAT_SINK past it.
func _test_seated_354() -> void:
	var grounds := {
		"flat": func(x: float) -> float: return 2.0,
		"slope": func(x: float) -> float: return 2.0 + 0.5 * x,
		"step": func(x: float) -> float: return 2.0 if x < 0.0 else 3.0,
	}
	for gname in grounds.keys():
		var f: Callable = grounds[gname]
		for kind in LooseItemSlice.KINDS:
			var mesh: Mesh = LooseItemSlice.loose_mesh(LooseItemSlice.variant_keys(kind)[0], kind)
			var bb: AABB = mesh.get_aabb() if mesh != null else LooseItemSlice.fallback_box().get_aabb()
			for yaw_i in 12:
				var basis := Basis(Vector3.UP, float(yaw_i) * TAU / 12.0).scaled(Vector3.ONE * LooseTable.base_scale(kind))
				var foot := LooseItemSlice.foot_of(basis, bb)
				var lowest := minf(f.call(-foot.x), minf(f.call(foot.x), f.call(0.0)))
				var y := lowest + LooseItemSlice.seat_lift(basis, bb)
				var bottom := y + bb.position.y * basis.y.length()
				assert_true(bottom <= lowest + 0.0001, "%s %s yaw %d: lowest point not above the ground" % [gname, kind, yaw_i])
				assert_true(bottom >= lowest - LooseItemSlice.SEAT_SINK - 0.0001, "%s %s yaw %d: buried no more than the sink" % [gname, kind, yaw_i])
	# a dig under an instance: the cached height is dropped with the surface and the item reads the new ground
	var slice := LooseItemSlice.new()
	slice.height_fn = func(_xz: Vector2) -> float: return 5.0
	slice._draw_y["t"] = { "xz": Vector2.ZERO, "y": 9.0 }
	assert_eq(slice._item_y("t", Vector2.ZERO, 0.0), 9.0, "a cached seat is kept")
	slice._draw_y.clear()
	assert_eq(slice._item_y("t", Vector2.ZERO, 0.0), 5.0, "after the cache drops, the instance re-seats on the new ground")
	slice.free()

## #914 — a stand-in drawn surface: `ground_at` answers `fn` (scene xz, relative to the surface) as the chunk surface does.
class FakeSurface extends Node3D:
	var fn: Callable
	var reads := 0
	func ground_at(p: Vector2) -> Dictionary:
		reads += 1
		return { "y": float(fn.call(p)) }

func _fake_surfaces(l: Node, fn: Callable) -> FakeSurface:
	var n := FakeSurface.new()
	n.fn = fn
	l._surfaces = [{ "node": n, "rect": Rect2(-1000, -1000, 2000, 2000), "pos": Vector2.ZERO, "y": 0.0 }]
	l._origin = Vector3.ZERO
	l._budget_end_us = Time.get_ticks_usec() + 1000000000
	return n

## #914 — where the drawn centre sits on the generator's height the ends are not read from the mesh (one drawn read,
## not three), and the seat still follows the slope; where the mesh differs (a dig) both ends are read from it.
func _test_end_reads_914() -> void:
	var gen := func(p: Vector2) -> float: return 2.0 + 0.5 * p.x
	var l := LooseItemSlice.new()
	l.height_fn = gen
	var n := _fake_surfaces(l, gen)
	var y := l._item_y("a", Vector2.ZERO, 0.0, NAN, Vector2(1.0, 0.0))
	assert_eq(l._last_end_reads, 0, "a drawn centre on the generator reads no end from the mesh")
	assert_eq(n.reads, 1, "one drawn read for the item")
	assert_true(is_equal_approx(y, 1.5), "the low end of the slope is still found (%.3f)" % y)
	n.fn = func(p: Vector2) -> float: return float(gen.call(p)) - 1.0   # dug a metre down
	n.reads = 0
	y = l._item_y("b", Vector2.ZERO, 0.0, NAN, Vector2(1.0, 0.0))
	assert_eq(l._last_end_reads, 2, "a drawn centre off the generator reads both ends from the mesh")
	assert_eq(n.reads, 3, "the centre and both ends")
	assert_true(is_equal_approx(y, 0.5), "seated on the dug ground's low end (%.3f)" % y)
	n.fn = func(p: Vector2) -> float: return float(gen.call(p)) + LooseItemSlice.CENTRE_MATCH * 0.5
	y = l._item_y("c", Vector2.ZERO, 0.0, NAN, Vector2(1.0, 0.0))
	assert_eq(l._last_end_reads, 0, "within CENTRE_MATCH the ends come from the generator")
	assert_true(absf(y - (1.5 + LooseItemSlice.CENTRE_MATCH * 0.5)) < 0.0001, "on the drawn centre's level (%.3f)" % y)
	y = l._item_y("d", Vector2.ZERO, 0.0, NAN)
	assert_eq(l._last_end_reads, 0, "no footprint: no end is read")
	n.free()
	l.free()

## #914 — `foot_centre_of` is zero for a centred mesh and the turned AABB centre for an off-centre one; an item whose
## mesh reaches past its origin to one side is seated by the ground under that side.
func _test_off_centre_914() -> void:
	var centred := AABB(Vector3(-1.0, 0.0, -0.25), Vector3(2.0, 0.5, 0.5))
	assert_eq(LooseItemSlice.foot_centre_of(Basis.IDENTITY, centred), Vector2.ZERO, "a centred mesh has no offset")
	var off := AABB(Vector3(0.0, 0.0, 0.0), Vector3(2.0, 0.5, 0.5))
	var c0 := LooseItemSlice.foot_centre_of(Basis.IDENTITY, off)
	assert_true(c0.is_equal_approx(Vector2(1.0, 0.25)), "the AABB centre off the origin (%s)" % c0)
	var turned := Basis(Vector3.UP, PI * 0.5)
	var c1 := LooseItemSlice.foot_centre_of(turned, off)
	assert_true(c1.is_equal_approx(Vector2(0.25, -1.0)), "turned with the instance (%s)" % c1)
	var scaled := Basis.IDENTITY.scaled(Vector3.ONE * 2.0)
	assert_true(LooseItemSlice.foot_centre_of(scaled, off).is_equal_approx(Vector2(2.0, 0.5)), "scaled with the instance")
	# a step down under the far end of the mesh (x past 1.9): only a footprint centred on the AABB reaches it
	var l := LooseItemSlice.new()
	l.height_fn = func(_p: Vector2) -> float: return 5.0
	var n := _fake_surfaces(l, func(p: Vector2) -> float: return 2.0 if p.x <= 1.9 else 1.0)
	var foot := LooseItemSlice.foot_of(Basis.IDENTITY, off)
	var centre := LooseItemSlice.foot_centre_of(Basis.IDENTITY, off)
	var y_old := l._item_y("old", Vector2.ZERO, 0.0, NAN, foot)
	var y_new := l._item_y("new", Vector2.ZERO, 0.0, NAN, foot, centre)
	assert_true(is_equal_approx(y_old, 2.0), "a footprint on the origin misses the step (%.3f)" % y_old)
	assert_true(is_equal_approx(y_new, 1.0), "the footprint under the mesh finds it (%.3f)" % y_new)
	n.free()
	l.free()

## #914 — `redraw` writes every record at REC_SIZE, and `_continue_reads` reads a full record (its seat lift and
## footprint centre by index, with no fallback for a short one).
func _test_records_914() -> void:
	var d := _drawn()
	var l: Node = d["slice"]
	assert_true(not l._drawn.is_empty(), "items were drawn")
	for e in l._drawn:
		assert_eq((e as Array).size(), LooseItemSlice.REC_SIZE, "a full record")
	remove_child(l)
	l.free()
	var l2 := LooseItemSlice.new()
	l2.height_fn = func(_p: Vector2) -> float: return 10.0
	var n := _fake_surfaces(l2, func(_p: Vector2) -> float: return 10.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = 1
	l2._unread = [[mm, 0, "r", Vector2(3.0, 4.0), Basis.IDENTITY, 1.0, 2.0, Vector2(0.5, 0.0), 0.5, Vector2.ZERO]]
	l2._continue_reads()
	# (a headless MultiMesh does not read its transforms back, so the height is checked where it is kept)
	assert_true(l2._draw_y.has("r") and is_equal_approx(float((l2._draw_y["r"] as Dictionary)["y"]), 10.0), "the drawn height was read and kept")
	assert_true(l2._unread.is_empty(), "nothing left")
	n.free()
	l2.free()
