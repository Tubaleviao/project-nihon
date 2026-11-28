extends "res://src/tests/test_support.gd"
## Phase 301 — shaping the ground: fill, flatten and smooth (`GroundShaping` geometry, `VoxelShape` host, wire and
## prediction), the filled span's life in the logs, and the shovel mode.

const DigBrush := preload("res://src/terrain/dig_brush.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const VoxelShape := preload("res://src/terrain/voxel_shape.gd")
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const VoxelRunsRef := preload("res://src/terrain/voxel_runs.gd")
const ShovelMode := preload("res://src/player/shovel_mode.gd")
const I18n := preload("res://src/core/i18n.gd")

const HOME := Vector2i(0, 0)
const AIM := Vector3(16.25, 2.0, 16.25)   # the middle of tile (32, 32) on the flat 2 m chunk
const STEP := 0.125

func register() -> void:
	_run_test("ground shaping: a fill spends exactly the inventory volume it adds, through the remainder", _test_fill_spends_volume)
	_run_test("ground shaping: a fill with too little in the pack is refused, nothing changed or spent", _test_fill_refused_short)
	_run_test("ground shaping: a fill never puts ground into a placed block's span", _test_fill_spares_placed)
	_run_test("ground shaping: a flatten leaves every column in the brush within one step of the plane", _test_flatten_tolerance)
	_run_test("ground shaping: the flatten plane is kept near and for a while, then reset", _test_flatten_plane_lifetime)
	_run_test("ground shaping: a smooth changes no total volume and lowers the largest step", _test_smooth_conserves)
	_run_test("ground shaping: a placed block neither moves nor takes ground in a smooth", _test_smooth_spares_placed)
	_run_test("ground shaping: the host refuses fill, flatten and smooth with a pick or bare hands", _test_tool_refused)
	_run_test("ground shaping: decode takes the host's op and rejects malformed ones", _test_decode_rejects)
	_run_test("ground shaping: a filled span survives compaction, sanitising and save/load", _test_fill_survives_compaction_and_save)
	_run_test("ground shaping: digging a filled span yields its fill material", _test_dig_filled_yields_fill)
	_run_test("ground shaping: a client's prediction matches the host, and a refusal rolls it back", _test_prediction_matches_host)
	_run_test("ground shaping: a flatten wire op gives the client the host's logs", _test_flatten_wire_logs)
	_run_test("ground shaping: a shaping hold takes shapeSeconds and its claim is bound to the op", _test_work_time_and_claim)
	_run_test("ground shaping: the shovel mode cycles only the ops the held tool can do", _test_shovel_mode)

# --- fixtures -------------------------------------------------------------------

func _brush_voxel() -> VoxelSlice:
	var v := _make_voxel()
	v._edit.brush_enabled = true
	return v

func _inventory(v: VoxelSlice, items: Dictionary = {}) -> InventorySlice:
	var inv := InventorySlice.new()
	add_child(inv)
	inv._max_weight = 1.0e9   # a pack that holds the soil a fill spends
	v.inventory_slice = inv
	for k in items:
		inv.add_item(k, int(items[k]))
	return inv

func _free(nodes: Array) -> void:
	for n in nodes:
		if n is Node and is_instance_valid(n):
			(n as Node).free()

func _logs(v: VoxelSlice) -> Dictionary:
	var out: Dictionary = {}
	for k in v._edits:
		out[k] = (v._edits[k] as Array).duplicate(true)
	return out

## Every cell the logs' fill ops hold, per material.
func _filled_cells(v: VoxelSlice) -> Dictionary:
	var out: Dictionary = {}
	for k in v._edits:
		for seg in VoxelRunsRef.fill_spans(v._edits[k]):
			out[seg[2]] = int(out.get(seg[2], 0)) + roundi((float(seg[1]) - float(seg[0])) / STEP)
	return out

func _top(v: VoxelSlice, tile: Vector2i) -> float:
	return v.column_top_at_tile(tile)

## The tops of the op's footprint tiles.
func _tops(v: VoxelSlice, op: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for t in GroundShaping.footprint(op):
		out[t] = _top(v, t)
	return out

func _largest_step(tops: Dictionary) -> float:
	var best := 0.0
	for t in tops:
		for off in GroundShaping.NEIGHBOURS:
			if tops.has(t + off):
				best = maxf(best, absf(float(tops[t]) - float(tops[t + off])))
	return best

func _sum(tops: Dictionary) -> float:
	var s := 0.0
	for t in tops:
		s += float(tops[t])
	return s

func _natural_add(v: VoxelSlice, tile: Vector2i, bottom: float, top: float) -> void:
	v._edit._append_edit(tile, { "op": "add", "bottom": bottom, "top": top, "material": "" })

func _remove(v: VoxelSlice, tile: Vector2i, bottom: float, top: float) -> void:
	v._edit._append_edit(tile, { "op": "remove", "bottom": bottom, "top": top })

func _changes(fn: Callable) -> Array:
	var changes: Array = []
	var on_changed := func(a: String, p: Vector3, n: Vector3, m: String) -> void: changes.append([a, p, n, m])
	GameBus.block_changed.connect(on_changed)
	fn.call()
	GameBus.block_changed.disconnect(on_changed)
	return changes

## A host and a client over the same flat chunk, both holding a shovel and soil.
func _host_client() -> Dictionary:
	var host := _brush_voxel()
	var hinv := _inventory(host, { "StoneShovel": 1, "Soil": 300 })
	var c := VoxelSlice.new()
	add_child(c)
	c._edit.brush_enabled = true
	c.is_authoritative = false
	var flat: Array = []
	flat.resize(VoxelSlice.CHUNK_SIZE * VoxelSlice.CHUNK_SIZE)
	flat.fill(2.0)
	c.build_chunk(HOME, flat)
	var cinv := _inventory(c, { "StoneShovel": 1, "Soil": 300 })
	# One process holds both: the client hears the host's change only when the test hands it over (a fill applied
	# twice is two fills, unlike a dig).
	if GameBus.block_changed.is_connected(c._on_block_changed):
		GameBus.block_changed.disconnect(c._on_block_changed)
	return { "host": host, "hinv": hinv, "client": c, "cinv": cinv }

# --- fill ------------------------------------------------------------------------------

func _test_fill_spends_volume() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var sh: RefCounted = v._edit._shape
	var before_rem := float(v._edit._dig._remainders_of("").get("Soil", 0.0))
	var ch := _changes(func() -> void: assert_true(bool(v._edit.shape_ground("fill", AIM, Vector3.UP, "")["success"]), "the fill succeeded"))
	assert_eq(ch.size(), 1, "one block_changed for the whole fill")
	assert_eq(str(ch[0][0]) if ch.size() > 0 else "", "shape", "with the shape action")
	var cells := int(_filled_cells(v).get("Soil", 0))
	assert_true(cells > 4, "the brush added many cells of soil (%d)" % cells)
	var spent := 400 - inv.get_item_count("Soil")
	var after_rem := float(v._edit._dig._remainders_of("").get("Soil", 0.0))
	var units := float(cells) / VoxelDig.unit_cells("Soil")
	assert_true(absf(float(spent) + before_rem - after_rem - units) < 1e-6,
		"items spent %d + remainder %.3f -> %.3f pay exactly the %.3f units added" % [spent, before_rem, after_rem, units])
	for k in v._edits:
		for op in v._edits[k]:
			if str(op.get("op", "")) == "add":
				assert_eq(str(op["material"]), "", "a fill adds natural ground (material \"\")")
				assert_eq(str(op.get("fill", "")), "Soil", "named by its fill material")
	assert_true(_top(v, Vector2i(32, 32)) > 2.0, "the aimed column rose")
	# Many small fills cost what one big fill does: the remainder carries the fraction between them.
	var total_cells := 0
	var total_spent := 0
	var v2 := _brush_voxel()
	var inv2 := _inventory(v2, { "StoneShovel": 1, "Soil": 400 })
	var rem0 := float(v2._edit._dig._remainders_of("").get("Soil", 0.0))
	for i in 4:
		v2._edit.shape_ground("fill", AIM + Vector3(2.0 * i, 0.0, 0.0), Vector3.UP, "")
	total_cells = int(_filled_cells(v2).get("Soil", 0))
	total_spent = 400 - inv2.get_item_count("Soil")
	var rem1 := float(v2._edit._dig._remainders_of("").get("Soil", 0.0))
	assert_true(absf(float(total_spent) + rem0 - rem1 - float(total_cells) / VoxelDig.unit_cells("Soil")) < 1e-6,
		"four fills spend exactly their total volume too (%d items, %d cells)" % [total_spent, total_cells])
	assert_true(sh != null, "the slice has a shaper")
	_free([inv, v, inv2, v2])

func _test_fill_refused_short() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 1 })
	var contents: Dictionary = inv.get_contents().duplicate(true)
	var durability: Variant = inv.get_durability_data().duplicate(true)
	var notices: Array = []
	var on_msg := func(k: String, _a: Array, _t: String) -> void: notices.append(k)
	GameBus.system_message.connect(on_msg)
	var ch := _changes(func() -> void: assert_false(bool(v._edit.shape_ground("fill", AIM, Vector3.UP, "")["success"]), "a fill the pack cannot pay is refused"))
	GameBus.system_message.disconnect(on_msg)
	assert_eq(ch.size(), 0, "nothing is broadcast")
	assert_true(v._edits.is_empty(), "nothing changed")
	assert_eq(inv.get_contents(), contents, "nothing spent")
	assert_eq(inv.get_durability_data(), durability, "not even the shovel's wear")
	assert_true(notices.has("notice.ground_fill_short"), "the player is told, as a key")
	assert_true(I18n.has_key("notice.ground_fill_short"), "the key is in the catalog")
	# Sand pays when there is no soil (the fabric's order is the preference, not a requirement).
	inv.add_item("Sand", 400)
	assert_true(bool(v._edit.shape_ground("fill", AIM, Vector3.UP, "")["success"]), "with sand in the pack it fills")
	assert_true(int(_filled_cells(v).get("Sand", 0)) > 0 and not _filled_cells(v).has("Soil"), "with sand")
	_free([inv, v])

func _test_fill_spares_placed() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var t := Vector2i(33, 32)
	v._edit._append_edit(t, { "op": "add", "bottom": 2.125, "top": 2.25, "material": "Stone" })   # a block hovering a step up
	v._edit.shape_ground("fill", AIM, Vector3.UP, "")
	for run in v.get_runs_at_tile(t):
		if str(run["material"]) == "Stone":
			assert_true(is_equal_approx(float(run["bottom"]), 2.125) and is_equal_approx(float(run["top"]), 2.25), "the placed block keeps its span")
		else:
			assert_true(float(run["top"]) <= 2.125 + 1e-6 or float(run["bottom"]) >= 2.25 - 1e-6, "no natural ground inside the block's span")
	_free([inv, v])

# --- flatten ---------------------------------------------------------------------------

func _test_flatten_tolerance() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	_natural_add(v, Vector2i(33, 32), 2.0, 2.5)    # a bump 4 steps up
	_natural_add(v, Vector2i(32, 31), 2.0, 2.25)
	_remove(v, Vector2i(31, 32), 1.5, 2.0)         # a pit 4 steps down
	_remove(v, Vector2i(32, 33), 1.75, 2.0)
	var p: Dictionary = v._edit._shape.plan("flatten", AIM, Vector3.UP, "")
	assert_eq(int(p["op"]["centre"][1]), 2000, "the first hit sets the plane on the aimed step")
	var r: Dictionary = v._edit.shape_ground("flatten", AIM, Vector3.UP, "")
	assert_true(bool(r["success"]), "the flatten succeeded")
	var tol := float(GameData.WORLD_SYSTEMS["DigBrushes"].get("flattenToleranceSteps")) * STEP
	var tops := _tops(v, p["op"])
	assert_true(tops.size() >= 9, "the footprint has many columns (%d)" % tops.size())
	for t in tops:
		assert_true(absf(float(tops[t]) - 2.0) <= tol + 1e-6, "column %s ends at %.3f, within %.3f of the plane" % [str(t), float(tops[t]), tol])
	assert_true((r["units"] as Dictionary).size() > 0, "what it cut was banked as a dig")
	assert_true(int(_filled_cells(v).get("Soil", 0)) == 6, "the pits were filled with soil (6 cells, got %d)" % int(_filled_cells(v).get("Soil", 0)))
	_free([inv, v])

func _test_flatten_plane_lifetime() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var sh: RefCounted = v._edit._shape
	var now := [1000]
	sh.clock_msec = func() -> int: return now[0]
	_natural_add(v, Vector2i(33, 32), 2.0, 2.5)
	v._edit.shape_ground("flatten", AIM, Vector3.UP, "")
	var near: Dictionary = sh.plan("flatten", AIM + Vector3(1.0, 0.5, 0.0), Vector3.UP, "")
	assert_eq(int(near["op"]["centre"][1]), 2000, "a hold nearby keeps the plane")
	var far: Dictionary = sh.plan("flatten", AIM + Vector3(8.0, 0.5, 0.0), Vector3.UP, "")
	assert_eq(int(far["op"]["centre"][1]), 2500, "a hold far away starts a new plane")
	now[0] += VoxelShape.FLATTEN_KEEP_MSEC + 1
	var late: Dictionary = sh.plan("flatten", AIM + Vector3(1.0, 0.5, 0.0), Vector3.UP, "")
	assert_eq(int(late["op"]["centre"][1]), 2500, "a hold after the timeout starts a new plane")
	assert_true(sh._planes.has(""), "the plane is per player")
	_free([inv, v])

# --- smooth ----------------------------------------------------------------------------

func _test_smooth_conserves() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1 })
	_natural_add(v, Vector2i(32, 32), 2.0, 2.5)    # a 4-step spike
	_natural_add(v, Vector2i(33, 32), 2.0, 2.25)
	var p: Dictionary = v._edit._shape.plan("smooth", AIM, Vector3.UP, "")
	var before := _tops(v, p["op"])
	var contents: Dictionary = inv.get_contents().duplicate(true)
	assert_true(bool(v._edit.shape_ground("smooth", AIM, Vector3.UP, "")["success"]), "the smooth succeeded")
	var after := _tops(v, p["op"])
	assert_true(absf(_sum(after) - _sum(before)) < 1e-6, "the sum of column heights is unchanged (%.3f -> %.3f)" % [_sum(before), _sum(after)])
	assert_true(_largest_step(after) < _largest_step(before), "the largest step falls (%.3f -> %.3f)" % [_largest_step(before), _largest_step(after)])
	var max_steps := int(GameData.WORLD_SYSTEMS["DigBrushes"].get("smoothMaxSteps"))
	for t in after:
		var moved := absf(float(after[t]) - float(before[t])) / STEP
		assert_true(moved <= float(max_steps) + 1e-6 and absf(moved - roundf(moved)) < 1e-6, "column %s moved whole steps, at most %d" % [str(t), max_steps])
	for k in inv.get_contents():
		if k != "StoneShovel":
			assert_eq(inv.get_item_count(k), int(contents.get(k, 0)), "a smooth spends and yields nothing (%s)" % k)
	# Pure: the geometry alone conserves volume on random columns too.
	var rng := RandomNumberGenerator.new()
	rng.seed = 301
	for n in 30:
		var op := { "shape": "sphere", "centre": [250, 2000, 250], "radius": 1000, "k": 250 }
		var cols: Dictionary = {}
		var hs: Dictionary = {}
		for tx in range(-2, 3):
			for tz in range(-2, 3):
				var h := 2000 + rng.randi_range(-4, 4) * DigBrush.STEP_MM
				cols[Vector2i(tx, tz)] = [[-96000, h, true]]
				hs[Vector2i(tx, tz)] = h
		var res := GroundShaping.smooth(op, cols, func(_x: int, _z: int, _b: int) -> Dictionary: return { "material": "Soil", "vein": {} },
			{ "Soil": true }, 2, 9400000)
		var delta := 0
		for rm in res["removes"]:
			delta -= int(rm[2][1]) - int(rm[2][0])
		for a in res["adds"]:
			delta += int(a[3]) - int(a[2])
		assert_eq(delta, 0, "random smooth %d conserves volume" % n)
	_free([inv, v])

func _test_smooth_spares_placed() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1 })
	var t := Vector2i(33, 32)
	_natural_add(v, Vector2i(32, 32), 2.0, 2.5)
	v._edit._append_edit(t, { "op": "add", "bottom": 2.0, "top": 2.125, "material": "Stone" })
	var before: Array = v.get_runs_at_tile(t).duplicate(true)
	v._edit.shape_ground("smooth", AIM, Vector3.UP, "")
	assert_eq(v.get_runs_at_tile(t), before, "the column under a placed block neither gives nor takes")
	_free([inv, v])

# --- trust -----------------------------------------------------------------------------

func _test_tool_refused() -> void:
	var Host := preload("res://src/core/work_host.gd")
	for items in [{ "StonePick": 1, "Soil": 400 }, { "Soil": 400 }]:
		var v := _brush_voxel()
		var inv := _inventory(v, items)
		_natural_add(v, Vector2i(32, 32), 2.0, 2.5)
		var logs := _logs(v)
		var h = Host.new()
		h.voxel_slice = v
		for kind in GroundShaping.OPS:
			assert_false(bool(v._edit.shape_ground(kind, AIM, Vector3.UP, "")["success"]), "%s refused holding %s" % [kind, str(items.keys())])
			assert_true(v._edit._shape.plan(kind, AIM, Vector3.UP, "").is_empty(), "no %s plan without a tool that lists it" % kind)
			assert_false(bool(h.start("", kind, "", AIM, Vector3.UP, {}, 0.0)["ok"]), "no %s work starts either" % kind)
		assert_eq(_logs(v), logs, "nothing changed")
		assert_eq(inv.get_item_count("Soil"), 400, "nothing spent")
		_free([inv, v])
	# The fabric's table: the shovel lists all three, picks and hands none.
	for op in GroundShaping.OPS:
		assert_true(VoxelShape.can("StoneShovel", op), "the shovel can %s" % op)
		assert_false(VoxelShape.can("StonePick", op), "a pick cannot %s" % op)
		assert_false(VoxelShape.can("hands", op), "bare hands cannot %s" % op)

func _test_decode_rejects() -> void:
	var op := { "shape": "sphere", "centre": [16250, 2375, 16250], "radius": 750, "k": 250 }
	var good := VoxelShape.encode("fill", op, "StoneShovel", {}, "Soil")
	var d := VoxelShape.decode(good)
	assert_eq(str(d.get("kind", "")), "fill", "a good op decodes")
	assert_eq(d.get("op", {}), op, "to the same op")
	assert_eq(str(d.get("fill", "")), "Soil", "with its fill")
	assert_false(VoxelShape.decode(VoxelShape.encode("flatten", op, "StoneShovel", { "v1": 3 }, "")).is_empty(), "a flatten that adds nothing decodes")
	assert_false(VoxelShape.decode(VoxelShape.encode("smooth", op, "StoneShovel", {}, "")).is_empty(), "a smooth decodes")
	var bad := [
		"", "fill", good + "|x", good.replace("fill|", "dig|"), good.replace("fill|", "carve|"),
		VoxelShape.encode("fill", op, "StoneShovel", {}, ""),          # a fill made of nothing
		VoxelShape.encode("smooth", op, "StoneShovel", {}, "Soil"),    # a smooth that spends
		VoxelShape.encode("fill", op, "StoneShovel", {}, "Ferrite"),   # not a fill material
		VoxelShape.encode("fill", op, "StonePick", {}, "Soil"),        # a pick cannot fill
		VoxelShape.encode("fill", op, "hands", {}, "Soil"),
		VoxelShape.encode("fill", op, "NoSuchTool", {}, "Soil"),
		good.replace("|750|", "|99999|"), good.replace("|750|", "|-1|"), good.replace("|750|", "|7.5|"),
		good.replace("sphere", "cone"), good.replace("16250,2375,16250", "16250,2375"),
		good.replace("16250,2375,16250", "a,b,c"), good.replace("|250|", "|5000|"),
		VoxelShape.encode("flatten", op, "StoneShovel", {}, "").replace("||", "|x@-1|"),
		good + "x".repeat(600),
	]
	for b in bad:
		assert_true(VoxelShape.decode(str(b)).is_empty(), "rejected: '%s'" % str(b).left(60))

# --- the filled span in the logs ----------------------------------------------------------

func _test_fill_survives_compaction_and_save() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	v._edit.shape_ground("fill", AIM, Vector3.UP, "")
	var key: String = v._tile_key(Vector2i(32, 32))
	var spans: Array = VoxelRunsRef.fill_spans(v._edits[key])
	var runs: Array = v.get_runs_at_tile(Vector2i(32, 32)).duplicate(true)
	assert_false(spans.is_empty(), "the aimed tile holds a filled span")
	# Compaction rewrites the log into what the column is: the runs and the filled spans stay.
	for i in VoxelSlice.MAX_TILE_OPS + 1:
		v._edit._append_edit(Vector2i(32, 32), { "op": "add", "bottom": 50.0 + i, "top": 50.5 + i, "material": "Stone" }, false)
		v._edit._append_edit(Vector2i(32, 32), { "op": "remove", "bottom": 50.0 + i, "top": 50.5 + i }, false)
	v._edit._compact_if_long(Vector2i(32, 32))
	assert_true((v._edits[key] as Array).size() <= VoxelSlice.MAX_TILE_OPS + spans.size() + 2, "the log was compacted (%d ops)" % (v._edits[key] as Array).size())
	assert_eq(VoxelRunsRef.fill_spans(v._edits[key]), spans, "the filled span survives compaction")
	assert_eq(v.get_runs_at_tile(Vector2i(32, 32)), runs, "and the runs are the same")
	# A dug-then-refilled cell is the column's natural shape again, and still filled.
	var t2 := Vector2i(40, 40)
	_remove(v, t2, 1.875, 2.0)
	v._edit._append_edit(t2, { "op": "add", "bottom": 1.875, "top": 2.0, "material": "", "fill": "Sand" })
	assert_eq(VoxelRunsRef.fill_spans(v._compact_ops(t2)), [[1.875, 2.0, "Sand"]], "a refilled natural column keeps its fill when compacted")
	# Save / load: the manifest through JSON into a fresh slice.
	var manifest: Variant = JSON.parse_string(JSON.stringify(v.get_chunk_manifest()))
	var w := _brush_voxel()
	w.apply_chunk_manifest(manifest)
	assert_eq(VoxelRunsRef.fill_spans(w._edits.get(key, [])), spans, "the filled span survives save/load")
	assert_eq(w.get_runs_at_tile(Vector2i(32, 32)), runs, "with the same runs")
	# Sanitising keeps a real fill and drops a bad one (the add itself stays, natural ground).
	var clean: Array = v._normalise_ops([
		{ "op": "add", "bottom": 2.0, "top": 2.5, "material": "", "fill": "Sand" },
		{ "op": "add", "bottom": 2.5, "top": 3.0, "material": "", "fill": "NoSuchMaterial" },
		{ "op": "add", "bottom": 3.0, "top": 3.5, "material": "", "fill": 7 },
	])
	assert_eq(str(clean[0].get("fill", "")), "Sand", "a fill of a fabric material is kept")
	assert_false(clean[1].has("fill") or clean[2].has("fill"), "a fill of anything else is dropped")
	assert_eq(clean.size(), 3, "the spans stay")
	_free([inv, v, w])

func _test_dig_filled_yields_fill() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Sand": 400 })
	v._edit.shape_ground("fill", AIM, Vector3.UP, "")
	var top := _top(v, Vector2i(32, 32))
	assert_true(top > 2.25, "the fill stands above the ground (%.3f)" % top)
	var cell := { "bottom": top - STEP, "top": top }
	assert_eq(str(v.natural_yield(Vector2i(32, 32), cell)["material"]), "Sand", "a filled cell is sand, at any depth")
	var sand := inv.get_item_count("Sand")
	var r: Dictionary = v.mine_block(Vector3(AIM.x, top, AIM.z), Vector3.UP, "")
	assert_true(bool(r["success"]), "the dig into the fill succeeded")
	assert_true(int((r["units"] as Dictionary).get("Sand", 0)) > 0, "digging the filled span yields sand (%s)" % str(r["units"]))
	assert_true(inv.get_item_count("Sand") > sand, "into the pack")
	_free([inv, v])

# --- wire and prediction --------------------------------------------------------------------

func _test_prediction_matches_host() -> void:
	for kind in ["fill", "flatten", "smooth"]:
		var p := _host_client()
		var host: VoxelSlice = p["host"]
		var c: VoxelSlice = p["client"]
		for v in [host, c]:
			_natural_add(v, Vector2i(33, 32), 2.0, 2.5)
			_remove(v, Vector2i(31, 32), 1.5, 2.0)
		var seq: int = c._predict.predict(kind, AIM, Vector3.UP, "")
		assert_true(seq > 0 and c._predict.is_pending(seq), "the %s is predicted" % kind)
		var predicted := _logs(c)
		var spans: Array = []
		var on_span := func(t: Vector2i, b: float, top: float) -> void: spans.append({ "tile": t, "bottom": b, "top": top })
		GameBus.block_edit_span.connect(on_span)
		var ch := _changes(func() -> void: host._edit.shape_ground(kind, AIM, Vector3.UP, ""))
		GameBus.block_edit_span.disconnect(on_span)
		assert_eq(ch.size(), 1, "the host broadcasts one %s op" % kind)
		assert_eq(spans.size(), 1, "and the span its ack carries")
		assert_eq(predicted, _logs(host), "the %s prediction made the host's logs already" % kind)
		c._predict.on_acked(seq, true, spans[0] if not spans.is_empty() else {})
		c._on_block_changed(ch[0][0], ch[0][1], ch[0][2], ch[0][3])
		assert_eq(_logs(c), _logs(host), "the confirmed %s is host state, applied once" % kind)
		assert_eq(c._predict.pending_count(), 0, "nothing pending")
		assert_eq(c._predict.mismatches, 0, "and no mismatch")
		var before := _logs(c)
		var seq2: int = c._predict.predict(kind, Vector3(20.25, 2.0, 20.25), Vector3.UP, "") if kind == "fill" else 0
		if seq2 > 0:
			assert_true(_logs(c) != before, "a second fill is predicted")
			c._predict.on_acked(seq2, false)
			assert_eq(_logs(c), before, "a refusal takes the whole op back")
		_free([p["host"], p["hinv"], p["client"], p["cinv"]])

func _test_flatten_wire_logs() -> void:
	var p := _host_client()
	var host: VoxelSlice = p["host"]
	var c: VoxelSlice = p["client"]
	for v in [host, c]:
		_natural_add(v, Vector2i(33, 32), 2.0, 2.5)
		_remove(v, Vector2i(32, 33), 1.75, 2.0)
	var ch := _changes(func() -> void: host._edit.shape_ground("flatten", AIM, Vector3.UP, ""))
	assert_eq(ch.size(), 1, "one op")
	assert_eq(str(VoxelShape.decode(str(ch[0][3])).get("kind", "")), "flatten", "a flatten op")
	c._on_block_changed(ch[0][0], ch[0][1], ch[0][2], ch[0][3])
	assert_eq(_logs(c), _logs(host), "a client that applies the flatten holds the host's logs exactly")
	# A centre nowhere near the change's position is refused.
	assert_false(bool(c._edit._shape.apply_wire(Vector3(900.0, 2.0, 900.0), Vector3.UP, str(ch[0][3]), 0)["applied"]), "an op far from its position is not applied")
	_free([p["host"], p["hinv"], p["client"], p["cinv"]])

func _test_work_time_and_claim() -> void:
	var Host := preload("res://src/core/work_host.gd")
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var shape_s := float(GameData.WORLD_SYSTEMS["DigBrushes"].get("shapeSeconds"))
	var h = Host.new()
	h.voxel_slice = v
	var st: Dictionary = h.start("", "fill", "", AIM, Vector3.UP, {}, 0.0)
	assert_true(bool(st["ok"]), "a fill hold starts")
	assert_true(absf(float(st["duration"]) - shape_s) < 1e-6, "a novice's shaping hold takes shapeSeconds (%.2f)" % float(st["duration"]))
	var other: Dictionary = h.resolve("", "smooth", "", AIM, Vector3.UP, {})
	assert_false(h.claim("", str(other.get("key", "x")), 999.0, true, str(other.get("plan", ""))), "a claim for another op is refused")
	var same: Dictionary = h.resolve("", "fill", "", AIM, Vector3.UP, {})
	assert_true(h.claim("", str(same["key"]), 999.0, true, str(same["plan"])), "the timed op completes")
	assert_false(h.claim("", str(same["key"]), 999.0, true, str(same["plan"])), "once: one op per completed hold")
	_free([inv, v])

func _test_shovel_mode() -> void:
	var m := ShovelMode.new()
	add_child(m)
	var inv := InventorySlice.new()
	add_child(inv)
	m.inventory = inv
	assert_eq(m.available(), ["dig"], "bare hands only dig")
	assert_eq(m.cycle(), "dig", "so the mode stays dig")
	inv.add_item("StonePick", 1)
	assert_eq(m.available(), ["dig"], "a pick only digs")
	inv.add_item("StoneShovel", 1)
	assert_eq(m.available(), ["dig", "fill", "flatten", "smooth"], "the shovel can do all four")
	assert_eq(m.cycle(), "fill", "the key cycles to fill")
	assert_eq(m.cycle(), "flatten", "then flatten")
	assert_true(m.visible and m.text != "", "and the line names the op")
	inv.consume_items({ "StoneShovel": 1 })
	assert_eq(m.effective(), "dig", "put the shovel away and a hold digs")
	for k in ["controls.shovel_mode", "shovel.op.dig", "shovel.op.fill", "shovel.op.flatten", "shovel.op.smooth"]:
		assert_true(I18n.has_key(k), "%s is in the catalog" % k)
	# A hold started in a shaping mode is that op's work, and its completion asks for the op.
	var Hold := preload("res://src/player/work_hold.gd")
	var hold: Control = Hold.new()
	add_child(hold)
	inv.add_item("StoneShovel", 1)
	hold.shovel_mode.inventory = inv
	hold.shovel_mode.mode = "smooth"
	var starts: Array = []
	var on_start := func(kind: String, _t: String, _p: Vector3, _n: Vector3, _e: Dictionary, _pid: String) -> void: starts.append(kind)
	var shapes: Array = []
	var on_shape := func(kind: String, _p: Vector3, _n: Vector3, _pid: String, _e: Dictionary) -> void: shapes.append(kind)
	GameBus.work_start_requested.connect(on_start)
	GameBus.ground_shape_requested.connect(on_shape)
	hold.press({ "kind": "block", "position": AIM, "normal": Vector3.UP, "exact": {} })
	GameBus.work_started.emit("shape:smooth", 0.1, "dig", "Soil")
	hold.tick(0.2, "", { "kind": "block", "position": AIM, "normal": Vector3.UP, "exact": {} })
	hold.release()
	GameBus.work_start_requested.disconnect(on_start)
	GameBus.ground_shape_requested.disconnect(on_shape)
	assert_eq(starts.slice(0, 1), ["smooth"], "the hold asks the host for smooth work")
	assert_eq(shapes, ["smooth"], "and its completion is one smooth request")
	_free([hold, m, inv])
