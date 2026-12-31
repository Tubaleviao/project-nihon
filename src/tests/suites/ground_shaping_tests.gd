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
const StructureSlice := preload("res://src/structure/structure_slice.gd")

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
	# Phase 301 review
	_run_test("ground shaping: a smooth tags each moved cell with the giver's material, never the receiver's depth", _test_smooth_keeps_material)
	_run_test("ground shaping: the host refuses an op in a newcomer claim zone or on another's structure", _test_where_refused)
	_run_test("ground shaping: a fill the pack cannot pay starts no work hold", _test_work_refused_short)
	_run_test("ground shaping: a refused tool gives the fill back, nothing spent", _test_fill_refunded_on_tool_failure)
	_run_test("ground shaping: a flatten fills as far as the pack pays, lowest first, the same on the client", _test_flatten_partial_fill)
	_run_test("ground shaping: a flatten fills with the ground it cuts before it opens the pack, and banks only the rest (#1021)", _test_flatten_cut_pays_fill)
	_run_test("ground shaping: a flatten never leaves the soil box empty between the pack and the saved slabs (#1021)", _test_flatten_box_stays)
	_run_test("ground shaping: a full pack keeps every saved slab when the cut covers the fill (#1021)", _test_flatten_full_pack)
	_run_test("ground shaping: a client with an empty pack predicts the fill its own cut pays (#1021)", _test_flatten_prediction_uses_cut)
	_run_test("ground shaping: a client keeps the flatten plane only once the host confirms it", _test_plane_on_confirmation)
	_run_test("ground shaping: stale flatten planes are pruned, and a leaving player's is forgotten", _test_planes_pruned)
	_run_test("ground shaping: a brush op replays each tile's filled spans once", _test_fill_memo)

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
	_rig_hand(inv, "StoneShovel" if items.has("StoneShovel") else "")   # Phase 309: the shovel in the pack is the one in hand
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
	_with_unit_volume(0.03125, _check_flatten_tolerance)   # Phase 370: counted by the slab, so the part paid shows in whole items

func _check_flatten_tolerance() -> void:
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
	assert_true((r["units"] as Dictionary).is_empty() and (r["spent"] as Dictionary).is_empty(), "the 6 cells it cut filled the pits: nothing banked, nothing spent")
	assert_eq(inv.get_item_count("Soil"), 400, "so the pack is as it was")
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
		{ "op": "add", "bottom": 3.5, "top": 4.0, "material": "", "fill": "Ferrite" },     # an ore: a tampered file
		{ "op": "add", "bottom": 4.0, "top": 4.5, "material": "", "fill": "Veilsteel" },
		{ "op": "add", "bottom": 4.5, "top": 5.0, "material": "", "fill": "Soil" },
	])
	assert_eq(str(clean[0].get("fill", "")), "Sand", "a fill of a fabric fill material is kept")
	assert_eq(str(clean[5].get("fill", "")), "Soil", "soil, which a smooth moves, is kept")
	assert_false(clean[1].has("fill") or clean[2].has("fill"), "a fill of anything else is dropped")
	assert_false(clean[3].has("fill") or clean[4].has("fill"), "a fill naming an ore or metal is dropped (no ground turns to ore)")
	assert_false(VoxelShape.taggable().has("Ferrite"), "ore is never taggable")
	assert_eq(clean.size(), 6, "the spans stay")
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
	var hand := _rig_hand(inv)
	assert_eq(m.available(), ["dig"], "bare hands only dig")
	assert_eq(m.cycle(), "dig", "so the mode stays dig")
	inv.add_item("StonePick", 1)
	assert_eq(m.available(), ["dig"], "a pick only digs")
	inv.add_item("StoneShovel", 1)
	hand["item"] = "StoneShovel"
	assert_eq(m.available(), ["dig", "fill", "flatten", "smooth", "pave"], "the shovel can do all four, and lay roads (Phase 235)")
	assert_eq(m.cycle(), "fill", "the key cycles to fill")
	assert_eq(m.cycle(), "flatten", "then flatten")
	assert_true(m.visible and m.text != "", "and the line names the op")
	inv.consume_items({ "StoneShovel": 1 })
	assert_eq(m.effective(), "dig", "put the shovel away and a hold digs")
	for k in ["controls.shovel_mode", "shovel.op.dig", "shovel.op.fill", "shovel.op.flatten", "shovel.op.smooth", "controls.row21"]:
		assert_true(I18n.has_key(k), "%s is in the catalog" % k)
	var legend: Array = preload("res://src/ui/input_labels.gd").controls_rows().filter(func(r) -> bool: return str(r["action"]) == "shovel_mode")
	assert_eq(legend.size(), 1, "the ? legend has a row for the shovel mode key")
	assert_eq(str(legend[0]["keys"]) if legend.size() > 0 else "", preload("res://src/ui/input_labels.gd").key_name(ShovelMode.KEY), "naming its key")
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

# --- Phase 301 review -------------------------------------------------------------------------

## A region dug to 2.875 m under the natural top (inside the 3 m topsoil), one tile two steps deeper (its top cell
## would be host rock by depth): the smooth moves a step of the giver's soil into it, and that cell stays soil.
func _test_smooth_keeps_material() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1 })
	for tx in range(28, 37):
		for tz in range(28, 37):
			_remove(v, Vector2i(tx, tz), -0.875, 2.0)
	var pit := Vector2i(33, 32)
	_remove(v, pit, -1.125, -0.875)
	var below := { "bottom": -1.25, "top": -1.125 }
	var by_depth := str(v.natural_yield(pit, below)["material"])
	assert_true(by_depth != "Soil", "plain ground that deep is not soil (%s)" % by_depth)
	var aim := Vector3(AIM.x, -0.875, AIM.z)
	assert_true(bool(v._edit.shape_ground("smooth", aim, Vector3.UP, "")["success"]), "the smooth succeeded")
	assert_true(is_equal_approx(_top(v, pit), -1.0), "the pit rose one step (%.3f)" % _top(v, pit))
	var moved := { "bottom": -1.125, "top": -1.0 }
	assert_eq(str(v.natural_yield(pit, moved)["material"]), "Soil", "the moved cell yields the giver's soil, not the depth's rock")
	assert_eq(VoxelRunsRef.fill_spans(v._edits[v._tile_key(pit)]), [[-1.125, -1.0, "Soil"]], "tagged with it in the log (it shows soil)")
	# The pure geometry: the tag is the giver's classified material even when it carries no fill.
	var op := { "shape": "sphere", "centre": [250, 2000, 250], "radius": 750, "k": 250 }
	var cols := { Vector2i(0, 0): [[-96000, 2500, true]], Vector2i(1, 0): [[-96000, 2000, true]] }
	var res := GroundShaping.smooth(op, cols, func(_x: int, _z: int, _b: int) -> Dictionary: return { "material": "Sand", "vein": {}, "fill": "" },
		{ "Sand": true }, 1, 9400000)
	assert_eq(str(res["adds"][0][4]) if not (res["adds"] as Array).is_empty() else "", "Sand", "the add carries the giver's material")
	_free([inv, v])

## A ground's claim zone over the aim refuses every op; so does a column holding another player's floor, while the
## actor's own floor does not.
func _test_where_refused() -> void:
	var reasons: Array = []
	var on_res := func(_p: String, action: String, ok: bool, reason: String) -> void:
		if action == "shape" and not ok:
			reasons.append(reason)
	GameBus.structure_resolved.connect(on_res)
	# Newcomer ground: its centre on the aimed tile (the cache is restored after).
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var NG := preload("res://src/world/newcomer_grounds.gd")
	var seed_v: int = v._world_seed()
	var had: bool = NG._cache.has(seed_v)
	var was: Variant = NG._cache.get(seed_v, [])
	NG._cache[seed_v] = [Vector2(AIM.x, AIM.z)]
	var logs := _logs(v)
	for kind in ["fill", "flatten"]:
		var ch := _changes(func() -> void: assert_false(bool(v._edit.shape_ground(kind, AIM + Vector3(0, 0.25, 0), Vector3.UP, "")["success"]), "a %s on a newcomer ground's heart is refused" % kind))
		assert_eq(ch.size(), 0, "nothing broadcast")
	assert_true(v._edit._shape.work_target("fill", AIM, Vector3.UP, "").is_empty(), "no work hold starts there either")
	assert_eq(_logs(v), logs, "nothing changed")
	assert_eq(inv.get_item_count("Soil"), 400, "nothing spent")
	assert_true(reasons.has("newcomer_ground"), "the player is told why (%s)" % str(reasons))
	if had:
		NG._cache[seed_v] = was
	else:
		NG._cache.erase(seed_v)
	assert_true(bool(v._edit.shape_ground("fill", AIM, Vector3.UP, "")["success"]), "away from the ground the fill works")
	_free([inv, v])
	# Another player's floor half a metre over the ground beside the aim: a flatten to a plane under it would fill
	# under it (a fill aimed there stops on the floor's own top, so the flatten is the case that reaches it).
	for owner in ["p3", "host"]:
		var w := _brush_voxel()
		var winv := _inventory(w, { "StoneShovel": 1, "Soil": 400 })
		var reg := PlayerRegistry.new()
		add_child(reg)
		reg.set_local_player("host")
		var st := StructureSlice.new()
		st.registry = reg
		add_child(st)
		w.structures = st
		var t := Vector2i(33, 32)
		w._edit._append_edit(t, { "op": "add", "bottom": 2.5, "top": 2.625, "material": "Stone" })
		assert_true(st.index_project(owner, "Stone", [{ "tile": t, "mm": 2500, "base": 2000 }]) != 0, "the floor is indexed")
		reasons.clear()
		var before := _logs(w)
		var r: Dictionary = w._edit.shape_ground("flatten", AIM + Vector3(0, 0.25, 0), Vector3.UP, "")
		if owner == "p3":
			assert_false(bool(r["success"]), "a flatten filling under another player's floor is refused")
			assert_eq(reasons, ["not_owner"], "with the structure's reason")
			assert_eq(_logs(w), before, "nothing changed")
			assert_eq(winv.get_item_count("Soil"), 400, "nothing spent")
		else:
			assert_true(bool(r["success"]), "under the actor's own floor the flatten works")
			var under := false
			for seg in VoxelRunsRef.fill_spans(w._edits[w._tile_key(t)]):
				under = under or (float(seg[0]) >= 2.0 - 1e-6 and float(seg[1]) <= 2.5 + 1e-6)
			assert_true(under, "and fills under it")
		_free([winv, w, st, reg])
	GameBus.structure_resolved.disconnect(on_res)
	assert_true(I18n.has_key("structure.refused.newcomer_ground") and I18n.has_key("structure.refused.not_owner"), "the reasons have catalog lines")

func _test_work_refused_short() -> void:
	var Host := preload("res://src/core/work_host.gd")
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 1 })
	var notices: Array = []
	var on_msg := func(k: String, _a: Array, _t: String) -> void: notices.append(k)
	GameBus.system_message.connect(on_msg)
	var h = Host.new()
	h.voxel_slice = v
	assert_true(v._edit._shape.work_target("fill", AIM, Vector3.UP, "").is_empty(), "no target for a fill the pack cannot pay")
	assert_false(bool(h.start("", "fill", "", AIM, Vector3.UP, {}, 0.0)["ok"]), "so no fill hold starts")
	GameBus.system_message.disconnect(on_msg)
	assert_true(notices.has("notice.ground_fill_short"), "and the player is told up front")
	inv.add_item("Soil", 400)
	assert_true(bool(h.start("", "fill", "", AIM, Vector3.UP, {}, 0.0)["ok"]), "with soil it starts")
	_free([inv, v])

func _test_fill_refunded_on_tool_failure() -> void:
	var v := _brush_voxel()
	var inv := _inventory(v, { "StoneShovel": 1, "Soil": 400 })
	var arr: Array = inv._durability.get("StoneShovel", [])
	assert_false(arr.is_empty(), "the shovel wears")
	for i in arr.size():
		arr[i] = 0.0   # worn out: `use_item` refuses it
	inv._durability["StoneShovel"] = arr
	var rem := (v._edit._dig._remainders_of("") as Dictionary).duplicate()
	var logs := _logs(v)
	assert_false(bool(v._edit.shape_ground("fill", AIM, Vector3.UP, "")["success"]), "a worn-out shovel fills nothing")
	assert_eq(inv.get_item_count("Soil"), 400, "the soil taken first is given back")
	assert_eq(v._edit._dig._remainders_of(""), rem, "the remainder is untouched")
	assert_eq(_logs(v), logs, "nothing changed")
	_free([inv, v])

## A pit of 4 cells each in 3 tiles (12 cells), 5 soil in the pack: the flatten cuts nothing (all at the plane or
## under it), fills 5 cells, the lowest first, and the client applying the wire op holds the host's logs.
func _test_flatten_partial_fill() -> void:
	_with_unit_volume(0.03125, _check_flatten_partial_fill)   # Phase 370: counted by the slab, so the part paid shows in whole items

func _check_flatten_partial_fill() -> void:
	var p := _host_client()
	var host: VoxelSlice = p["host"]
	var c: VoxelSlice = p["client"]
	var hinv: InventorySlice = p["hinv"]
	hinv.consume_items({ "Soil": hinv.get_item_count("Soil") - 5 })
	var pits := { Vector2i(32, 32): 1.5, Vector2i(33, 32): 1.75, Vector2i(31, 32): 1.5 }
	for v in [host, c]:
		for t in pits:
			_remove(v, t, float(pits[t]), 2.0)
	var notices: Array = []
	var on_msg := func(k: String, _a: Array, _t: String) -> void: notices.append(k)
	GameBus.system_message.connect(on_msg)
	var res := [{}]
	var ch := _changes(func() -> void: res[0] = host._edit.shape_ground("flatten", AIM, Vector3.UP, ""))
	GameBus.system_message.disconnect(on_msg)
	assert_true(bool(res[0].get("success", false)), "a flatten the pack pays in part still runs")
	assert_eq(int(_filled_cells(host).get("Soil", 0)), 5, "it filled exactly the 5 cells the pack paid")
	assert_eq(hinv.get_item_count("Soil"), 0, "spending all 5 items")
	assert_true(notices.has("notice.ground_fill_short"), "the player is told the rest was short")
	# Lowest first: the two 1.5 m pits take their bottom cells before the 1.75 m pit is touched.
	assert_true(is_equal_approx(_top(host, Vector2i(33, 32)), 1.75), "the shallower pit waits (%.3f)" % _top(host, Vector2i(33, 32)))
	assert_true(is_equal_approx(_top(host, Vector2i(31, 32)) + _top(host, Vector2i(32, 32)), 1.875 + 1.75),
		"the deeper pits share the 5 cells, walk order first (%.3f, %.3f)" % [_top(host, Vector2i(31, 32)), _top(host, Vector2i(32, 32))])
	assert_eq(ch.size(), 1, "one op")
	var w: Dictionary = VoxelShape.decode(str(ch[0][3]) if ch.size() > 0 else "")
	assert_eq(int(w.get("cells", -1)), 5, "the wire names the count")
	c._on_block_changed(ch[0][0], ch[0][1], ch[0][2], ch[0][3])
	assert_eq(_logs(c), _logs(host), "the client that did not act holds the host's logs exactly")
	# The count's grammar is strict.
	var op := { "shape": "sphere", "centre": [16250, 2000, 16250], "radius": 750, "k": 250 }
	var good := VoxelShape.encode("flatten", op, "StoneShovel", {}, "Soil", 5)
	assert_eq(int(VoxelShape.decode(good).get("cells", -1)), 5, "a flatten paid in part decodes")
	for bad in [good.replace("Soil:5", "Soil:0"), good.replace("Soil:5", "Soil:05"), good.replace("Soil:5", "Soil:-5"),
			good.replace("Soil:5", "Soil:x"), good.replace("Soil:5", "Soil:5:5"), good.replace("Soil:5", ":5"),
			good.replace("Soil:5", "Soil:99999999"), VoxelShape.encode("fill", op, "StoneShovel", {}, "Soil", 5)]:
		assert_true(VoxelShape.decode(bad).is_empty(), "rejected: '%s'" % bad.right(30))
	# Pure: the lowest cells, each column kept from its own bottom.
	assert_eq(GroundShaping.lowest_cells([[0, 0, 1000, 1500, "Soil"], [1, 0, 1250, 1500, "Soil"]], 3),
		[[0, 0, 1000, 1375, "Soil"]], "lowest first, the first column's tie cell before the second's")
	assert_eq(GroundShaping.lowest_cells([[0, 0, 1000, 1500, "Soil"], [1, 0, 1250, 1500, "Soil"]], 4),
		[[0, 0, 1000, 1375, "Soil"], [1, 0, 1250, 1375, "Soil"]], "ties in walk order")
	_free([p["host"], p["hinv"], p["client"], p["cinv"]])

const PLANE_Y := 2.0

## Ground to level in `v`: a bump of `up` steps and pits of `down` steps in all, spread over tiles inside the brush.
func _uneven(v: VoxelSlice, up: int, down: int) -> void:
	for t: Vector2i in [Vector2i(33, 32), Vector2i(32, 31)]:
		var n := mini(up, 4)
		if n > 0:
			_natural_add(v, t, PLANE_Y, PLANE_Y + n * STEP)
		up -= n
	for t: Vector2i in [Vector2i(32, 32), Vector2i(31, 32), Vector2i(32, 33)]:
		var n := mini(down, 4)
		if n > 0:
			_remove(v, t, PLANE_Y - n * STEP, PLANE_Y)
		down -= n
	assert_true(up <= 0 and down <= 0, "the fixture holds what was asked for")

## Soil in hand, in slabs: the whole items and the saved part of one.
func _soil_slabs(v: VoxelSlice, inv: InventorySlice) -> float:
	return (float(inv.get_item_count("Soil")) + float(v._edit._dig._remainders_of("").get("Soil", 0.0))) * VoxelDig.unit_cells("Soil")

func _flatten(v: VoxelSlice) -> Dictionary:
	return v._edit.shape_ground("flatten", AIM, Vector3.UP, "")

func _test_flatten_cut_pays_fill() -> void:
	_with_unit_volume(0.03125, _check_flatten_cut_pays_fill)   # counted by the slab, so every cell shows in whole items
	# Counted by the shovelful: soil dug, filled and saved always adds up, whichever part pays.
	var uc := VoxelDig.unit_cells("Soil")
	for case: Array in [[8, 12, 0, 1], [8, 5, 0, 0], [2, 9, 3, 2], [8, 8, 0, 0], [5, 2, int(uc) - 1, 0]]:
		var v := _brush_voxel()
		var inv := _inventory(v, { "StoneShovel": 1, "Soil": case[3] })
		v._edit._dig._local_remainder[""] = { "Soil": float(case[2]) / uc }
		_uneven(v, case[0], case[1])
		var had := _soil_slabs(v, inv)
		assert_true(bool(_flatten(v)["success"]), "%s flattens" % str(case))
		var filled := int(_filled_cells(v).get("Soil", 0))
		assert_eq(filled, case[1], "%s fills every pit" % str(case))
		assert_true(absf(_soil_slabs(v, inv) - (had + float(case[0]) - float(filled))) < 1e-6,
			"%s: had + cut - filled is what is left (%.2f)" % [str(case), _soil_slabs(v, inv)])
		_free([inv, v])

func _check_flatten_cut_pays_fill() -> void:
	# [bump cells, pit cells, soil held] -> [cells filled, soil left, spent, banked]
	for case: Array in [
			[[4, 3, 0], [3, 1, 0, 1]],    # an empty pack: the cut pays, one slab is over
			[[4, 9, 0], [4, 0, 0, 0]],    # a cut that is not enough fills as far as it goes
			[[4, 9, 3], [7, 0, 3, 0]],    # and the pack adds its own
			[[4, 9, 20], [9, 15, 5, 0]],  # which gives only what the cut lacks
			[[8, 4, 20], [4, 24, 0, 4]]]:
		var v := _brush_voxel()
		var inv := _inventory(v, { "StoneShovel": 1, "Soil": case[0][2] })
		_uneven(v, case[0][0], case[0][1])
		var r := _flatten(v)
		assert_true(bool(r["success"]), "%s flattens" % str(case[0]))
		assert_eq([int(_filled_cells(v).get("Soil", 0)), inv.get_item_count("Soil"), int((r["spent"] as Dictionary).get("Soil", 0)),
			int((r["units"] as Dictionary).get("Soil", 0))], case[1], "%s: filled, left, spent, banked" % str(case[0]))
		_free([inv, v])

func _test_flatten_box_stays() -> void:
	var uc := int(VoxelDig.unit_cells("Soil"))
	# One item and no slab saved; a fill larger than the cut breaks into it. Then a cut that completes an item.
	for case: Array in [[2, 9, 0, 1], [8, 1, uc - 4, 0], [8, 1, uc - 4, 1]]:
		var v := _brush_voxel()
		var inv := _inventory(v, { "StoneShovel": 1, "Soil": case[3] })
		v._edit._dig._local_remainder[""] = { "Soil": float(case[2]) / uc }
		_uneven(v, case[0], case[1])
		var empty: Array = []
		var look := func(_a: Variant = null, _b: Variant = null) -> void:
			if inv.get_item_count("Soil") <= 0 and v._edit._dig.credit_slabs(v._edit._dig._remainders_of("")).is_empty():
				empty.append(true)
		GameBus.inventory_changed.connect(look)
		GameBus.dig_credit_synced.connect(look)
		var ok := bool(_flatten(v)["success"])
		GameBus.inventory_changed.disconnect(look)
		GameBus.dig_credit_synced.disconnect(look)
		assert_true(ok, "%s flattens" % str(case))
		assert_true(empty.is_empty(), "%s: at every change the box holds an item or slabs" % str(case))
		_free([inv, v])

func _test_flatten_full_pack() -> void:
	var uc := int(VoxelDig.unit_cells("Soil"))
	for case: Array in [[8, 1, uc - 2, uc - 2], [8, 8, uc - 2, uc - 2], [8, 1, 3, 10], [2, 6, 10, 6]]:   # cut, fill, saved before, saved after
		var v := _brush_voxel()
		var inv := _inventory(v, { "StoneShovel": 1 })
		inv._max_weight = inv.get_current_weight()
		v._edit._dig._local_remainder[""] = { "Soil": float(case[2]) / uc }
		_uneven(v, case[0], case[1])
		assert_true(bool(_flatten(v)["success"]), "%s flattens" % str(case))
		assert_eq(int(_filled_cells(v).get("Soil", 0)), case[1], "%s fills every pit" % str(case))
		assert_eq(inv.get_item_count("Soil"), 0, "%s: nothing fits the pack" % str(case))
		assert_true(absf(_soil_slabs(v, inv) - float(case[3])) < 1e-6, "%s: %.2f slabs stay saved" % [str(case), _soil_slabs(v, inv)])
		_free([inv, v])

func _test_flatten_prediction_uses_cut() -> void:
	for case: Array in [[4, 3], [4, 9]]:   # a cut that covers the fill, and one that does not
		var p := _host_client()
		var host: VoxelSlice = p["host"]
		var c: VoxelSlice = p["client"]
		for inv: InventorySlice in [p["hinv"], p["cinv"]]:
			inv.consume_items({ "Soil": inv.get_item_count("Soil") })
		for v in [host, c]:
			_uneven(v, case[0], case[1])
		var seq: int = c._predict.predict("flatten", AIM, Vector3.UP, "")
		assert_true(seq > 0, "%s: the flatten is predicted" % str(case))
		assert_eq(int(_filled_cells(c).get("Soil", 0)), mini(case[0], case[1]), "%s: the fill is on screen before the host answers" % str(case))
		_flatten(host)
		assert_eq(_logs(c), _logs(host), "%s: as the host makes it" % str(case))
		_free([p["host"], p["hinv"], p["client"], p["cinv"]])

func _test_plane_on_confirmation() -> void:
	var p := _host_client()
	var host: VoxelSlice = p["host"]
	var c: VoxelSlice = p["client"]
	for v in [host, c]:
		_natural_add(v, Vector2i(33, 32), 2.0, 2.5)
	var seq: int = c._predict.predict("flatten", AIM, Vector3.UP, "")
	assert_true(seq > 0, "the flatten is predicted")
	assert_false(c._edit._shape._planes.has(""), "the prediction sets no plane")
	c._predict.on_acked(seq, false)
	assert_false(c._edit._shape._planes.has(""), "a refused flatten leaves none behind")
	var seq2: int = c._predict.predict("flatten", AIM, Vector3.UP, "")
	var spans: Array = []
	var on_span := func(t: Vector2i, b: float, top: float) -> void: spans.append({ "tile": t, "bottom": b, "top": top })
	GameBus.block_edit_span.connect(on_span)
	var ch := _changes(func() -> void: host._edit.shape_ground("flatten", AIM, Vector3.UP, ""))
	GameBus.block_edit_span.disconnect(on_span)
	c._predict.on_acked(seq2, true, spans[0] if not spans.is_empty() else {})
	c._on_block_changed(ch[0][0], ch[0][1], ch[0][2], ch[0][3])
	assert_true(c._edit._shape._planes.has(""), "the host's confirmed flatten sets the plane")
	_free([p["host"], p["hinv"], p["client"], p["cinv"]])

func _test_planes_pruned() -> void:
	var v := _brush_voxel()
	var sh: RefCounted = v._edit._shape
	var now := [1000]
	sh.clock_msec = func() -> int: return now[0]
	var op := { "shape": "sphere", "centre": [16250, 2000, 16250], "radius": 750, "k": 250 }
	sh.note_plane("a", op)
	sh.note_plane("b", op)
	now[0] += VoxelShape.FLATTEN_KEEP_MSEC + 1
	sh.note_plane("c", op)
	assert_eq(sh._planes.keys(), ["c"], "planes no hold can keep are pruned when one is noted")
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	gr._voxel = v
	gr._ground_shaping_wiring._on_player_left("c")
	assert_true(sh._planes.is_empty(), "a player who leaves takes their plane")
	gr._voxel = null
	gr.free()
	v.free()

func _test_fill_memo() -> void:
	var v := _brush_voxel()
	var t := Vector2i(40, 40)
	v._edit._append_edit(t, { "op": "add", "bottom": 2.0, "top": 2.5, "material": "", "fill": "Sand" })
	var started: bool = v._edit.begin_fill_memo()
	assert_true(started, "the memo starts")
	assert_false(v._edit.begin_fill_memo(), "a nested op does not restart it")
	var first: Array = v._edit.fill_spans_of(t)
	(v._edits[v._tile_key(t)] as Array).append({ "op": "remove", "bottom": 2.0, "top": 2.5 })
	assert_eq(v._edit.fill_spans_of(t), first, "within one op the tile's spans are replayed once")
	v._edit.end_fill_memo(started)
	assert_true(v._edit.fill_spans_of(t).is_empty(), "after it, the log is read afresh")
	var cell := { "bottom": 2.0, "top": 2.125 }
	assert_true(str(v.natural_yield(t, cell)["material"]) != "Sand", "and the yield follows the log")
	v.free()
