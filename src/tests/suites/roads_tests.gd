extends "res://src/tests/test_support.gd"
## Phase 235 — roads: the fabric surfaces, laying a road with a shovel (host checks, ownership, xp), the speed on foot
## and mounted (weather still applies), persistence, the minimap lines, and the host's speed cap reading its own voxels.

const RoadRules := preload("res://src/roads/road_rules.gd")
const RoadMap := preload("res://src/roads/road_map.gd")
const RoadWiring := preload("res://src/roads/road_wiring.gd")
const StructureSlice := preload("res://src/structure/structure_slice.gd")
const ClanSlice := preload("res://src/clan/clan_slice.gd")
const WorkHost := preload("res://src/core/work_host.gd")
const I18n := preload("res://src/core/i18n.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const AdminRules := preload("res://src/admin/admin_rules.gd")
const RoadLaying := preload("res://src/roads/road_laying.gd")

func register() -> void:
	_run_test("roads: the fabric surfaces, their multipliers and the material lookup", _test_rules)
	_run_test("roads: a stone road lays, speed on it is the fabric multiplier times SPEED, one tile beside it is not, rain still slows it", _test_walk_speed)
	_run_test("roads: a mount on a road moves at its speed times the road's mount multiplier", _test_mount_speed)
	_run_test("roads: a road tile survives save and reload and is drawn on the minimap as a line", _test_persist_and_minimap)
	_run_test("roads: the host refuses no tool, no item, another's structure and a tile that is not open ground; Building xp is granted", _test_refusals)
	_run_test("roads: the work host times a pave by the surface and binds the claim to the tile and item", _test_work_host)
	_run_test("roads: the host's cap accepts road speed on a road and corrects it off road", _test_host_cap)
	_run_test("roads: every road key and the pave op are in both catalog columns", _test_catalog)
	_run_test("roads: a block placed on a road and mined restores the road tile, one laid into its span does not", _test_road_map_cover)
	_run_test("roads: the minimap refreshes on an edit revision and re-cuts a truncated set when the player moves", _test_minimap_revision_and_resort)

## `a` within 0.0001 of `b`.
func assert_near(a: float, b: float, msg: String) -> void:
	assert_true(absf(a - b) < 0.0001, "%s (%f against %f)" % [msg, a, b])

# ── rig ──────────────────────────────────────────────────────────────────

func _xyz(tx: int, tz: int, y: float = 2.0) -> Vector3:
	return Vector3(float(tx) * 0.5 + 0.25, y, float(tz) * 0.5 + 0.25)

## A flat chunk (ground at 2 m), p1 (a shovel, 4 stone paving, 2 packed dirt), p2 (hammer, ashite), p3 (a shovel, no road item),
## p4 (paving, no shovel); the structure index wired in.
func _rig() -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	for p in ["p1", "p2", "p3", "p4"]:
		reg.ensure_player(p)
	reg.get_inventory("p1").add_item("StoneShovel", 1)
	reg.get_inventory("p1").add_item("StonePaving", 4)
	reg.get_inventory("p1").add_item("PackedDirt", 2)
	reg.get_inventory("p2").add_item("StoneHammer", 1)
	reg.get_inventory("p2").add_item("Ashite", 4)
	reg.get_inventory("p2").add_item("StoneShovel", 1)
	reg.get_inventory("p2").add_item("Gravel", 2)
	reg.get_inventory("p3").add_item("StoneShovel", 1)
	reg.get_inventory("p4").add_item("StonePaving", 2)
	# Phase 309: each pack holds its tool (p2 the hammer; a test that paves with p2 swaps to the shovel).
	var hands := {
		"p1": _rig_hand(reg.get_inventory("p1"), "StoneShovel"),
		"p2": _rig_hand(reg.get_inventory("p2"), "StoneHammer"),
		"p3": _rig_hand(reg.get_inventory("p3"), "StoneShovel"),
	}
	var clans := ClanSlice.new()
	clans.registry = reg
	add_child(clans)
	var st := StructureSlice.new()
	st.registry = reg
	st.clans = clans
	add_child(st)
	var v := _make_voxel()
	v.is_authoritative = true
	v.player_registry = reg
	v.structures = st
	return { "reg": reg, "clans": clans, "st": st, "v": v, "hands": hands }

func _free_rig(r: Dictionary) -> void:
	r["v"].free()
	r["st"].free()
	r["clans"].free()
	r["reg"].free()

func _lay(r: Dictionary, pid: String, tx: int, tz: int) -> bool:
	return r["v"]._edit._roads.lay(_xyz(tx, tz), Vector3.UP, pid, {})

## The road factor `PlayerSlice._move` applies to `body` (the same call, on its own voxel slice and mount state).
func _road_under(body: PlayerSlice) -> float:
	return RoadRules.road_factor_at(body.voxel_slice, Vector2(body.get_position().x, body.get_position().z), body.mounted)

func _top(v: Node, tx: int, tz: int) -> Dictionary:
	return (v.get_runs_at_tile(Vector2i(tx, tz)) as Array)[-1]

## A player body standing at `at` (feet), reading `v`'s roads.
func _stand(v: Node, at: Vector3) -> PlayerSlice:
	var b := PlayerSlice.new()
	b.render_visuals = true
	b.voxel_slice = v
	add_child(b)
	b.spawn_at(at)
	return b

# ── tests ────────────────────────────────────────────────────────────────

func _test_rules() -> void:
	var all := RoadRules.surfaces()
	assert_eq(all.keys().size(), 3, "three surfaces: packed dirt, gravel, stone paving")
	for name: String in all:
		var row: Dictionary = all[name]
		assert_true(float(row["walkMultiplier"]) >= 1.0 and float(row["mountMultiplier"]) >= 1.0, "%s never slows travel" % name)
		assert_eq(RoadRules.surface_for_material(str(row["material"])), name, "%s is found by its material" % name)
		assert_true(GameData.MATERIALS.has(str(row["material"])), "%s lays a real material" % name)
		assert_true(GameData.RECIPES.has(str(row["recipe"])), "%s has a recipe" % name)
	assert_eq(RoadRules.materials_best_first()[0], "StonePaving", "stone paving is the best surface")
	assert_eq(RoadRules.walk_multiplier("StonePaving"), float(all["stone_paving"]["walkMultiplier"]), "the walk multiplier is the fabric's")
	assert_eq(RoadRules.mount_multiplier("Gravel"), float(all["gravel"]["mountMultiplier"]), "the mount multiplier is the fabric's")
	assert_eq(RoadRules.walk_multiplier("Ashite"), 1.0, "a natural material is no road")
	assert_eq(RoadRules.walk_multiplier(""), 1.0, "nor is natural ground")
	assert_false(RoadRules.is_road_material("Concrete"), "concrete is not a road")
	assert_eq(RoadRules.road_factor_at(null, Vector2.ZERO, false), 1.0, "no voxel slice, no road")

func _test_walk_speed() -> void:
	var r := _rig()
	var v: Node = r["v"]
	assert_true(_lay(r, "p1", 20, 20), "a stone road is laid")
	var top := _top(v, 20, 20)
	assert_eq(str(top["material"]), "StonePaving", "the top layer is the road")
	assert_eq(float(top["top"]), 2.0, "the ground keeps its height")
	assert_eq(float(top["bottom"]), 2.0 - v.STEP_HEIGHT, "one layer thick")
	assert_eq(int(r["reg"].get_inventory("p1").get_item_count("StonePaving")), 3, "one paving was spent")
	var mult: float = RoadRules.walk_multiplier("StonePaving")
	var on := _stand(v, _xyz(20, 20))
	assert_eq(PlayerSlice.walking_speed(false, 1.0, _road_under(on)), PlayerSlice.SPEED * mult, "on the road: SPEED times the fabric multiplier")
	assert_true(mult > 1.0, "and a road is faster")
	on.spawn_at(_xyz(21, 20))
	assert_eq(PlayerSlice.walking_speed(false, 1.0, _road_under(on)), PlayerSlice.SPEED, "one tile beside it: unchanged")
	assert_eq(PlayerSlice.walking_speed(false, 1.0), PlayerSlice.SPEED, "the default road factor changes nothing")
	assert_eq(PlayerSlice.walking_speed(true, 1.0, mult), PlayerSlice.SPEED * PlayerSlice.SWIM_SPEED_FACTOR, "swimming ignores a road")
	# Rain still slows the walk on the road.
	var w := _weather_rig()
	on.weather_slice = w
	w.set_override(w.cell_of(Vector2i.ZERO), "rain", 2)
	var rain: float = w.move_factor("rain")
	assert_true(rain < 1.0, "rain slows the walk")
	on.spawn_at(_xyz(20, 20))
	assert_eq(on._weather_factor_now(), rain, "the body is under the rain")
	var wet := PlayerSlice.walking_speed(false, on._weather_factor_now(), _road_under(on))
	assert_near(wet, PlayerSlice.SPEED * rain * mult, "on the road in rain: SPEED x rain x the road")
	assert_true(wet < PlayerSlice.SPEED * mult, "rain still slows it")
	on.free()
	w.free()
	_free_rig(r)

func _test_mount_speed() -> void:
	var r := _rig()
	var v: Node = r["v"]
	assert_true(_lay(r, "p1", 20, 20), "a road is laid")
	var b := _stand(v, _xyz(20, 20))
	assert_false(b.mounted, "on foot by default")
	var walk := PlayerSlice.walking_speed(false, 1.0, _road_under(b))
	assert_eq(walk, PlayerSlice.SPEED * RoadRules.walk_multiplier("StonePaving"), "on foot: the walk multiplier")
	b.mounted = true
	b.mount_speed_factor = 2.0
	var f := _road_under(b)
	assert_eq(f, RoadRules.mount_multiplier("StonePaving"), "mounted: the mount multiplier")
	assert_eq(PlayerSlice.walking_speed(false, 1.0, f) * b.mount_speed_factor, PlayerSlice.SPEED * 2.0 * RoadRules.mount_multiplier("StonePaving"), "the mount's speed times the road multiplier")
	b.spawn_at(_xyz(30, 30))
	assert_eq(_road_under(b), 1.0, "off the road a mount is as fast as before")
	b.free()
	_free_rig(r)

func _test_persist_and_minimap() -> void:
	var r := _rig()
	var v: Node = r["v"]
	for tx in [20, 21, 22]:
		assert_true(_lay(r, "p1", tx, 20), "tile %d is laid" % tx)
	var edits: Dictionary = JSON.parse_string(JSON.stringify(v.get_edits()))   # through a save file
	var v2 := _make_voxel()
	v2.apply_edits(edits)
	for tx in [20, 21, 22]:
		assert_eq(str(_top(v2, tx, 20)["material"]), "StonePaving", "tile %d is still a road after a reload" % tx)
		assert_eq(float(_top(v2, tx, 20)["top"]), 2.0, "at the same height")
	assert_eq(RoadRules.road_factor_at(v2, Vector2(10.25, 10.25), false), RoadRules.walk_multiplier("StonePaving"), "and still fast")
	var rw := RoadRules.walk_multiplier("StonePaving")
	assert_eq(RoadRules.road_factor_at(v2, Vector2(10.25, 10.25), false, 2.0), rw, "a body on the road gets its factor")
	assert_eq(RoadRules.road_factor_at(v2, Vector2(10.25, 10.25), false, 9.0), 1.0, "a body far above it does not")
	assert_eq(RoadRules.road_factor_at(v2, Vector2(10.25, 10.25), false, -4.0), 1.0, "nor one far below it")
	assert_eq(RoadMap.road_tiles(v2._edits).size(), 3, "the projection finds the three tiles")
	var segs := RoadMap.segments(RoadMap.road_tiles(v2._edits))
	assert_eq(segs.size(), 2, "joined by two lines")
	for s: Array in segs:
		assert_true(absf((s[0] as Vector2).distance_to(s[1]) - v.TILE_SIZE) < 0.001, "each line joins neighbouring tile centres")
	# A road that was dug up is no road.
	v2.mine_block(_xyz(21, 20), Vector3.UP, "")
	assert_eq(RoadMap.road_tiles(v2._edits).size(), 2, "a dug tile leaves the projection")
	# The minimap draws them.
	var mm := Minimap.new()
	mm.voxel_slice = v
	mm.size = Vector2(168, 168)
	mm.set_player_pos(Vector2(11.0, 10.25))
	var lines: Array = mm.road_lines(Vector2(168, 168), true)
	assert_eq(lines.size(), 2, "the minimap holds the two lines of the strip")
	var rect := Rect2(Vector2.ZERO, Vector2(168, 168))
	for s: Array in lines:
		assert_true(rect.has_point(s[0]) or rect.has_point(s[1]), "inside the view")
	mm.set_player_pos(Vector2(900.0, 900.0))
	assert_eq(mm.road_lines(Vector2(168, 168), true).size(), 0, "far from the player nothing is drawn")
	mm.free()
	v2.free()
	_free_rig(r)

func _test_refusals() -> void:
	var r := _rig()
	var v: Node = r["v"]
	var notes: Array = []
	var structure_notes: Array = []
	var on_note := func(key: String, _args: Array, _pid: String) -> void: notes.append(key)
	var on_struct := func(_pid: String, action: String, ok: bool, reason: String) -> void: structure_notes.append([action, ok, reason])
	GameBus.system_message.connect(on_note)
	GameBus.structure_resolved.connect(on_struct)
	var before: Array = v.get_runs_at_tile(Vector2i(20, 20)).duplicate(true)
	assert_false(_lay(r, "p3", 20, 20), "no road item: refused")
	assert_true(notes.has(RoadRules.key("noItem")), "and told, as a key")
	assert_false(_lay(r, "p4", 20, 20), "no shovel: refused")
	assert_true(notes.has(RoadRules.key("needsShovel")), "and told")
	assert_eq(v.get_runs_at_tile(Vector2i(20, 20)), before, "nothing changed")
	assert_eq(int(r["reg"].get_inventory("p4").get_item_count("StonePaving")), 2, "and nothing was spent")
	assert_false(v._edit._roads.lay(_xyz(20, 20), Vector3.RIGHT, "p1", {}), "a side face is no ground to pave")
	assert_false(v._edit._roads.lay(_xyz(20, 20, 40.0), Vector3.UP, "p1", {}), "an aim far from the column's top surface is no ground to pave")
	# The best surface the pack holds is spent first; a road is not re-laid.
	assert_true(_lay(r, "p1", 20, 20), "p1 lays")
	assert_true(notes.has(RoadRules.key("laid")), "and is told the tile was laid")
	assert_eq(int(r["reg"].get_inventory("p1").get_item_count("PackedDirt")), 2, "the best surface (paving) was the one spent")
	assert_false(_lay(r, "p1", 20, 20), "an existing road is not paved again")
	assert_true(notes.has(RoadRules.key("notGround")), "and told so")
	assert_eq(int(r["reg"].get_inventory("p1").get_item_count("StonePaving")), 3, "nothing more was spent")
	# Building xp: the work row times the surface's xp.
	var xp := int(r["reg"].get_skill_xp("p1", "Building"))
	assert_eq(xp, int(RoadRules.row_for_material("StonePaving")["xp"]) * int(WorkSkills.row("pave")["xp"]), "Building xp was granted for the tile")
	# Another's structure: p2 builds, p1 may not pave beside it, may pave far away.
	assert_true(r["v"].place_block(_xyz(40, 40, 2.0), Vector3.UP, "Ashite", "p2"), "p2 builds a block")
	var mine_before: Array = v.get_runs_at_tile(Vector2i(41, 40)).duplicate(true)
	assert_false(_lay(r, "p1", 41, 40), "p1 may not pave against p2's structure")
	assert_true(structure_notes.any(func(n: Array) -> bool: return n[0] == "pave" and not n[1]), "and is told why")
	assert_eq(v.get_runs_at_tile(Vector2i(41, 40)), mine_before, "the tile is untouched")
	r["hands"]["p2"]["item"] = "StoneShovel"
	assert_true(_lay(r, "p2", 41, 40), "p2 paves beside their own structure (with the gravel they hold)")
	assert_eq(str(_top(v, 41, 40)["material"]), "Gravel", "in gravel")
	assert_true(_lay(r, "p1", 60, 60), "far from anyone's structure p1 may pave")
	assert_true(r["st"].structure_at(Vector2i(60, 60), 2.0 - float(v.STEP_HEIGHT) * 0.5) != 0, "the road is p1's, in the structure index (Phase 205)")
	assert_false(bool(v.mine_block(_xyz(60, 60), Vector3.UP, "p2").get("success", false)), "so a stranger may not dig it up")
	# Digging a road tile works and yields the road item.
	var dug: Dictionary = v.mine_block(_xyz(60, 60), Vector3.UP, "p1")
	assert_true(bool(dug.get("success", false)), "a road tile is dug like a placed block")
	assert_eq(str(dug.get("material", "")), "StonePaving", "and yields its material")
	GameBus.system_message.disconnect(on_note)
	GameBus.structure_resolved.disconnect(on_struct)
	_free_rig(r)

func _test_work_host() -> void:
	var r := _rig()
	var v: Node = r["v"]
	var wh := WorkHost.new()
	wh.voxel_slice = v
	var t: Dictionary = wh.resolve("p1", "pave", "", _xyz(20, 20), Vector3.UP, {})
	assert_false(t.is_empty(), "a pave hold starts")
	assert_eq(float(t["duration"]), float(RoadRules.row_for_material("StonePaving")["layingSeconds"]), "timed by the surface it would lay")
	assert_eq(str(t["material"]), "StonePaving", "of the best road item in the pack")
	assert_true(str(t["plan"]).contains("StonePaving") and str(t["key"]).begins_with("road:"), "bound to the item and the tile")
	assert_true(wh.resolve("p3", "pave", "", _xyz(20, 20), Vector3.UP, {}).is_empty(), "no hold without a road item")
	assert_true(wh.resolve("p4", "pave", "", _xyz(20, 20), Vector3.UP, {}).is_empty(), "no hold without a shovel")
	assert_true(_lay(r, "p1", 20, 20), "the tile is laid")
	assert_true(wh.resolve("p1", "pave", "", _xyz(20, 20), Vector3.UP, {}).is_empty(), "no hold on a road")
	wh = null
	_free_rig(r)

func _test_host_cap() -> void:
	var r := _rig()
	var v: Node = r["v"]
	for tx in range(20, 40):
		r["reg"].get_inventory("p1").add_item("StonePaving", 1)
		assert_true(_lay(r, "p1", tx, 20), "tile %d is laid" % tx)
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([5, 6]))
	n.peer_speed_cap = func(peer: int) -> float: return RoadWiring.foot_cap(v, n.get_last_known_state(peer), 1.0)
	_key_peer(n, 5)   # Phase 228: only a keyed peer's reports are read
	n.set_player_id(5, "player_5_1_cafe")
	_key_peer(n, 6)
	n.set_player_id(6, "player_6_1_cafe")
	var foot := PlayerSlice.SPEED * RoadWiring.FOOT_SLACK
	var road := foot * RoadRules.walk_multiplier("StonePaving")
	assert_near(RoadWiring.foot_cap(v, _xyz(20, 20), 1.0), road, "the cap on a road is the road's")
	assert_near(RoadWiring.foot_cap(v, _xyz(20, 40), 1.0), foot, "and off it the walking cap")
	assert_near(RoadWiring.foot_cap(v, _xyz(20, 20), 0.5), road, "a stat under 1 never lowers it")
	assert_near(RoadWiring.foot_cap(v, _xyz(20, 20), 1.0, 2.0, true), road * 2.0 * AdminRules.FLY_SPEED_FACTOR, "admin moves multiply in")
	# A walker on the road reports a leg above the off-road budget but inside the road's.
	var leg := (foot + road) * 0.5
	var start := _xyz(20, 20)
	n._route_c2h(5, { "type": "player_moved", "position": [start.x, start.y, start.z] })
	n._route_c2h(5, { "type": "player_moved", "position": [start.x + leg, start.y, start.z] })
	assert_true(absf(n.get_last_known_state(5).x - (start.x + leg)) < 0.01, "road speed on the road is accepted")
	# The same leg off the road is corrected to the budget.
	var off := _xyz(20, 60)
	n._route_c2h(6, { "type": "player_moved", "position": [off.x, off.y, off.z] })
	n._route_c2h(6, { "type": "player_moved", "position": [off.x + leg, off.y, off.z] })
	var got: float = n.get_last_known_state(6).x - off.x
	assert_true(got < leg - 0.1 and got <= foot * NetworkingSlice.NetPackets.MotionGuard.SPEED_BUDGET_SECONDS + 0.01, "road speed off the road is corrected (got %f)" % got)
	# The pull-back's own arrival does not refill the budget: the same leg straight after is cut again.
	var back: Vector3 = n.get_last_known_state(6)
	n._route_c2h(6, { "type": "player_moved", "position": [back.x, back.y, back.z] })
	n._route_c2h(6, { "type": "player_moved", "position": [back.x + leg, back.y, back.z] })
	assert_true(n.get_last_known_state(6).x - back.x < leg - 0.1, "arriving at a pull-back is no fresh budget")
	# A client that folds across the antimeridian reports the same ground under another name: measured through it.
	var lap := float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS
	var edge := Vector3(lap * 0.5 - 1.0, 2.0, 10.0)
	n._m2.motion.note_teleport(5, WorldPos.from_world(edge.x, edge.y, edge.z))
	n._route_c2h(5, { "type": "player_moved", "position": [edge.x, edge.y, edge.z] })
	n._route_c2h(5, { "type": "player_moved", "position": [edge.x + 2.0 - lap, edge.y, edge.z] })
	assert_near(n.get_last_known_state(5).x, edge.x + 2.0 - lap, "a fold is two metres of travel, not a lap")
	# A report at the spot the host itself just teleported the peer to is not travel.
	n._m2.motion.note_teleport(6, WorldPos.from_world(400.0, 2.0, 0.0))
	n._route_c2h(6, { "type": "player_moved", "position": [400.0, 2.0, 0.0] })
	assert_eq(n.get_last_known_state(6).x, 400.0, "a teleport's arrival is accepted")
	n._route_c2h(6, { "type": "player_moved", "position": [900.0, 2.0, 0.0] })
	assert_true(n.get_last_known_state(6).x < 410.0, "and a jump after it is corrected as usual")
	# A client that builds its landing ground before reporting from there arrives after the slice's pending window
	# (`TELEPORT_PENDING_MSEC`, a `/bring` on a slow machine): still an arrival, not travel.
	var late: Vector3 = n.get_last_known_state(6) + Vector3(30.0, 0.0, 0.0)
	n._m2.motion.note_teleport(6, WorldPos.from_world(late.x, late.y, late.z))
	n._m2.motion.teleport_arrivals[6]["msec"] = Time.get_ticks_msec() - NetworkingSlice.TELEPORT_PENDING_MSEC - 2000
	n._route_c2h(6, { "type": "player_moved", "position": [late.x, late.y, late.z] })
	assert_near(n.get_last_known_state(6).x, late.x, "a late teleport arrival is accepted")
	# Past the arrival grace the spot is judged as travel again.
	var stale: Vector3 = late + Vector3(30.0, 0.0, 0.0)
	n._m2.motion.note_teleport(6, WorldPos.from_world(stale.x, stale.y, stale.z))
	n._m2.motion.teleport_arrivals[6]["msec"] = Time.get_ticks_msec() - NetworkingSlice.NetPackets.MotionGuard.TELEPORT_ARRIVAL_GRACE_MSEC - 1000
	n._route_c2h(6, { "type": "player_moved", "position": [stale.x, stale.y, stale.z] })
	assert_true(n.get_last_known_state(6).x < stale.x - 0.1, "an arrival past the grace is judged as travel")
	# A jump past the earned budget onto a place the host knows is the client's own respawn: a relocation, not travel.
	# Anywhere else, road speed off the road is still cut.
	var here: Vector3 = n.get_last_known_state(6)
	var beds: Array = [here + Vector3(200.0, 0.0, 0.0), here + Vector3(400.0, 0.0, 0.0)]
	n._m2.motion.places_of = func(_peer: int) -> Array: return beds   # Phase 385: only a place the host knows
	n._route_c2h(6, { "type": "player_moved", "position": [here.x + 200.0, here.y, here.z] })
	assert_near(n.get_last_known_state(6).x, here.x + 200.0, "an on-foot relocation to a known place is accepted")
	# A second jump at once is not a respawn: relocations are rate-limited, so a cheat cannot chain them.
	n._route_c2h(6, { "type": "player_moved", "position": [here.x + 400.0, here.y, here.z] })
	assert_true(n.get_last_known_state(6).x < here.x + 300.0, "a second relocation at once is corrected")
	var at: Vector3 = n.get_last_known_state(6)
	for i in 6:
		n._route_c2h(6, { "type": "player_moved", "position": [at.x + leg * float(i + 1), at.y, at.z] })
	assert_true(n.get_last_known_state(6).x < at.x + leg * 6.0 - 0.1, "and road speed off the road after it is still corrected")
	n.free()
	_free_rig(r)

func _test_catalog() -> void:
	for which in ["noItem", "notGround", "needsShovel", "laid"]:
		var key := RoadRules.key(which)
		assert_true(key != "" and I18n.has_key(key) and I18n.t(key) != key, "%s has text" % key)
	assert_true(I18n.has_key("shovel.op.pave"), "the pave mode is named")
	for name: String in RoadRules.surfaces():
		assert_true(I18n.content("item", str(RoadRules.surfaces()[name]["material"]), "name") != "", "%s is named" % name)
	assert_true(RoadLaying.CLOSED_SITE_KEY != "" and I18n.has_key(RoadLaying.CLOSED_SITE_KEY) and I18n.t(RoadLaying.CLOSED_SITE_KEY) != RoadLaying.CLOSED_SITE_KEY, "the closed-site refusal has text")

func _road_op(kind: String, material: String, bottom: float, top: float) -> Dictionary:
	return { "op": kind, "material": material, "bottom": bottom, "top": top }

func _test_road_map_cover() -> void:
	var laid := _road_op("add", "StonePaving", 1.5, 2.0)
	assert_true(RoadMap.ops_leave_road([laid]), "a laid road is a road")
	var block := _road_op("add", "Ashite", 2.0, 2.5)
	assert_false(RoadMap.ops_leave_road([laid, block]), "a block placed on it covers it")
	assert_true(RoadMap.ops_leave_road([laid, block, _road_op("remove", "", 2.0, 2.5)]), "mining the block shows the road again")
	assert_false(RoadMap.ops_leave_road([laid, _road_op("remove", "", 1.5, 2.0)]), "digging the road itself ends it")
	var into := _road_op("add", "Ashite", 1.5, 2.0)
	assert_false(RoadMap.ops_leave_road([laid, into]), "a block laid into its span replaces it")
	assert_false(RoadMap.ops_leave_road([laid, into, _road_op("remove", "", 1.5, 2.0)]), "and mining that block leaves no road")
	assert_true(RoadMap.ops_leave_road([laid, into, laid]), "a road laid again is a road")
	assert_false(RoadMap.ops_leave_road([laid, block, _road_op("add", "Ashite", 2.5, 3.0), _road_op("remove", "", 2.5, 3.0)]), "one of two covers mined: still covered")
	assert_false(RoadMap.ops_leave_road([laid, _road_op("add", "Ashite", 2.0, 3.0), _road_op("remove", "", 2.5, 3.0)]), "half a cover mined: still covered")

func _test_minimap_revision_and_resort() -> void:
	var v := _make_voxel()
	var laid := _road_op("add", "StonePaving", 1.5, 2.0)
	for t in [Vector2i(20, 20), Vector2i(21, 20), Vector2i(400, 20), Vector2i(401, 20)]:
		v._edits[v._tile_key(t)] = [laid.duplicate()]
		v._bump_edit_rev(v._tile_key(t))
	var mm := Minimap.new()
	mm.voxel_slice = v
	mm.size = Vector2(168, 168)
	mm.set_player_pos(Vector2(10.25, 10.25))
	assert_eq(mm.road_segments(true).size(), 2, "two strips of two tiles are two lines")
	# A block placed on a road keeps the edit count but moves the revision: the cache refreshes without waiting.
	var key: String = v._tile_key(Vector2i(21, 20))
	(v._edits[key] as Array).append(_road_op("add", "Ashite", 2.0, 2.5))
	v._bump_edit_rev(key)
	mm._road_stamp = -100000
	var segs: Array = mm.road_segments()
	assert_eq(segs.size(), 2, "the covered tile leaves its line: a dot and the far line")
	var dots := 0
	for s: Array in segs:
		if s[0] == s[1]:
			dots += 1
	assert_eq(dots, 1, "tile 20 is a lone dot")
	(v._edits[key] as Array).append(_road_op("remove", "", 2.0, 2.5))
	v._bump_edit_rev(key)
	mm._road_stamp = -100000
	segs = mm.road_segments()
	assert_eq(segs.size(), 2, "mining the block brings the line back")
	dots = 0
	for s: Array in segs:
		if s[0] == s[1]:
			dots += 1
	assert_eq(dots, 0, "both strips are lines again")
	# A truncated set is re-cut for the player's new position.
	mm.road_max_segments = 1
	mm._road_stamp = -100000
	mm.set_player_pos(Vector2(10.25, 10.25))
	mm.road_segments(true)
	assert_eq(mm._road_segments.size(), 1, "cut to one segment")
	assert_true((mm._road_segments[0][0] as Vector2).x < 50.0, "the one kept is the strip near the player")
	mm.set_player_pos(Vector2(200.25, 10.25))
	mm._road_stamp = -100000
	assert_true((mm.road_segments()[0][0] as Vector2).x > 100.0, "after the player walks 190 m the kept segment is the far strip")
	mm.free()
	v.free()
