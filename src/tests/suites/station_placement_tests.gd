extends "res://src/tests/test_support.gd"
## Phase 268 — stations are made, carried and placed from the hotbar: the fabric table, no B/N/V shortcuts,
## the hotbar ghost (shown only with a station item, following the aim, the host's own refusal), the use input's
## one request with its rotation, the host paying one item and refusing without it, and the owner picking a
## placed station up again (another player, or the owner out of reach, refused).

const StationRules := preload("res://src/world/station_rules.gd")
const StationPlacer := preload("res://src/player/station_placer.gd")
const ChestSlice := preload("res://src/world/chest_slice.gd")
const ClanSlice := preload("res://src/clan/clan_slice.gd")
const StationWiring := preload("res://src/world/station_wiring.gd")
const Hotbar := preload("res://src/ui/hotbar.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const I18n := preload("res://src/core/i18n.gd")

const AT := Vector3(10.5, 2.0, 10.5)

func register() -> void:
	_run_test("stations: every placeable type has a placement item tagged station, each item a recipe, and it fits half a pack", _test_table)
	_run_test("stations: B, N and V no longer place or cycle stations, and no label names them", _test_no_shortcuts)
	_run_test("stations: no station item selected, no ghost; one selected, the ghost follows the aim with the host's refusal", _test_ghost)
	_run_test("stations: the use input emits one placement request with the rotation R turned", _test_request)
	_run_test("stations: the host refuses a placement without the item and consumes one on success", _test_host_pays)
	_run_test("stations: the owner picks a placed station up and gets its item back; others and the far owner are refused", _test_pick_up)
	_run_test("stations (391): a clan's chest and door are the clan's: a former member neither opens, picks up nor passes them", _test_clan_lock_leaver)
	_run_test("stations: a station's owner and rotation persist, and a client's copy carries no owner", _test_persistence)
	_run_test("stations: a hotbar box with a station item is a station box, and selecting it arms the player", _test_hotbar_kind)
	_run_test("stations: every placement notice has text in both catalog columns", _test_catalog)
	_run_test("stations (376): a player's own view lists their benches and bed, a dismantle removes one, nobody else's are in it, and the map marks each", _test_own_stations)
	_run_test("stations (366): every placed station draws its own model, foot on the ground; no visuals keeps the box", _test_placed_models)

# ── rig ──────────────────────────────────────────────────────────────────

## A host GameRoot (not in the tree) with a registry (p1, p2), a station slice and the station wiring wired; every
## player stands at `pos[pid]` (AT unless moved).
func _rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	reg.set_local_player("host")
	for p in ["p1", "p2"]:
		reg.ensure_player(p)
	var st := StationSlice.new()
	add_child(st)
	root._registry = reg
	root._station = st
	root._is_client = false
	var w := StationWiring.new()
	w.root = root
	var pos := {}
	w.position_of = func(pid: String) -> Variant: return pos.get(pid, AT)
	return { "root": root, "reg": reg, "st": st, "w": w, "pos": pos }

func _free_rig(r: Dictionary) -> void:
	r["w"].unwire()
	r["st"].free()
	r["reg"].free()
	r["root"].free()

func _inv(r: Dictionary, pid: String) -> Node:
	return r["reg"].get_inventory(pid)

func _place(r: Dictionary, pid: String, item: String, off: Vector3, rot := 0) -> String:
	r["w"]._last_place.clear()
	return r["w"].resolve("place", { "item": item, "ox": off.x, "oy": off.y, "oz": off.z, "rot": rot }, pid)

# ── tests ────────────────────────────────────────────────────────────────

func _test_table() -> void:
	var st := StationSlice.new()
	add_child(st)
	for t: String in st.placeable_station_types():
		var item := StationRules.placement_item(t)
		assert_true(item != "", "%s has a placement item" % t)
		assert_eq(st.placement_item(t), item, "and the slice pays %s with it" % t)
		assert_eq(StationRules.type_for_item(item), t, "%s places %s" % [item, t])
		var made := false
		for k in GameData.RECIPES:
			for o: Dictionary in (GameData.RECIPES[k].get("recipe") as Dictionary).get("outputs", []):
				made = made or str(o.get("item", "")) == item
		assert_true(made or item == "Hearth", "a recipe makes %s" % item)
		# A crafted or picked-up station goes into the pack: one must fit an empty pack with room for a kit.
		var inv := InventorySlice.new()
		add_child(inv)
		assert_true(inv.add_item(item, 1), "an empty pack takes one %s" % item)
		assert_true(inv.get_current_weight() <= inv.get_max_weight() * 0.5,
			"%s weighs at most half the pack (%.1f of %.1f kg)" % [item, inv.get_current_weight(), inv.get_max_weight()])
		inv.free()
	assert_eq(StationRules.placement_item("carpentry bench"), "CarpentryBench", "the first station is the carpentry bench")
	var bench: Dictionary = GameData.RECIPES["RecipeCarpentryBench"].get("recipe")
	assert_eq(str(bench.get("station", "x")), "", "made by hand")
	assert_eq(StationRules.type_for_item("FerritePick"), "", "a pick places nothing")
	st.free()

func _test_no_shortcuts() -> void:
	var st := StationSlice.new()
	add_child(st)
	var p := PlayerSlice.new()
	add_child(p)
	p.station_slice = st
	p.spawn_at(AT)
	var sent: Array = []
	var on := func(a: String, args: Dictionary, pid: String) -> void: sent.append([a, args, pid])
	GameBus.station_intent.connect(on)
	for key in [KEY_B, KEY_N, KEY_V]:
		var ev := InputEventKey.new()
		ev.keycode = key
		ev.pressed = true
		p._unhandled_input(ev)
	assert_eq(st.get_all_stations().size(), 0, "B, N and V place no station")
	assert_false(st.is_preview_visible(), "and show no ghost")
	assert_true(sent.filter(func(s: Array) -> bool: return s[0] == "place").is_empty(), "nor ask the host to place one")
	assert_false(p.has_method("_cycle_station_type") or p.has_method("_place_station"), "the cycle and place handlers are gone")
	assert_false(st.has_method("cycle_station_type"), "and so is the slice's cycle")
	GameBus.station_intent.disconnect(on)
	for row: Dictionary in InputLabels.controls_rows():
		if str(row["action"]) == "station":
			assert_false(str(row["keys"]).contains("V"), "the station row no longer names V")
	p.free()
	st.free()

func _test_ghost() -> void:
	var st := StationSlice.new()
	add_child(st)
	var inv := InventorySlice.new()
	add_child(inv)
	var placer := StationPlacer.new()
	placer.select("Thornwood")
	assert_eq(placer.update(st, inv, AT, "", true), "-", "no station item selected: no ghost")
	assert_false(st.is_preview_visible(), "nothing is drawn")
	placer.select("CarpentryBench")
	assert_eq(placer.update(st, inv, AT, "", true), "-", "a station item the pack does not hold shows no ghost")
	inv.add_item("CarpentryBench", 1)
	assert_eq(placer.update(st, inv, AT, "", true), "", "with the item the ghost shows at the aim, placeable")
	assert_true(st.is_preview_visible(), "the ghost is drawn")
	assert_eq(st.preview_position(), st.snap_to_grid(AT), "at the snapped aimed spot")
	var other := Vector3(20.2, 3.0, 4.7)
	placer.update(st, inv, other, "", true)
	assert_eq(st.preview_position(), st.snap_to_grid(other), "and follows the aim")
	assert_eq(st.place_station("forge", st.snap_to_grid(other)) != "", true, "a station stands there")
	var why := placer.update(st, inv, other, "", true)
	assert_true(why.begins_with("too_close_station"), "the ghost reports the overlap")
	assert_eq(why, st.place_refusal("carpentry bench", other, inv, ""), "the same refusal the host checks")
	assert_false(st.preview_ok(), "and is tinted refused")
	assert_true(placer.hint().contains("("), "the hint names the reason")
	placer.update(st, inv, AT, "", false)
	assert_false(st.is_preview_visible(), "a frozen world hides it")
	inv.free()
	st.free()

func _test_request() -> void:
	var st := StationSlice.new()
	add_child(st)
	var p := PlayerSlice.new()
	add_child(p)
	p.station_slice = st
	var inv := InventorySlice.new()
	add_child(inv)
	p.inventory_slice = inv
	p.spawn_at(AT)
	inv.add_item("Forge", 1)
	var sent: Array = []
	var on := func(a: String, args: Dictionary, pid: String) -> void: sent.append([a, args, pid])
	GameBus.station_intent.connect(on)
	GameBus.hotbar_station_selected.emit("Forge")
	var r := InputEventKey.new()
	r.keycode = KEY_R
	r.pressed = true
	p._unhandled_input(r)
	p._unhandled_input(r)
	assert_eq(p._station_placer.rotation, 2, "R turns the ghost a quarter turn each press")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	p._unhandled_input(click)
	assert_eq(sent.size(), 1, "the use input emits one request")
	if sent.size() == 1:
		assert_eq(sent[0][0], "place", "a placement")
		assert_eq(sent[0][1]["item"], "Forge", "of the selected item")
		assert_eq(int(sent[0][1]["rot"]), 2, "with the rotation")
		assert_eq(sent[0][2], "", "the host binds who asks")
	assert_eq(st.get_all_stations().size(), 0, "nothing is placed on this machine")
	GameBus.hotbar_station_selected.emit("")
	p._unhandled_input(r)
	assert_eq(p._station_placer.rotation, 0, "with no station item R is the material cycle again")
	GameBus.station_intent.disconnect(on)
	p.free()
	inv.free()
	st.free()

func _test_host_pays() -> void:
	var r := _rig()
	var st: StationSlice = r["st"]
	assert_eq(_place(r, "p1", "Forge", Vector3(1, 0, 0)), "no_item", "a placement whose item is not in the bag is refused")
	assert_eq(st.get_all_stations().size(), 0, "and places nothing")
	_inv(r, "p1").add_item("Forge", 1)
	assert_eq(_place(r, "p1", "FerritePick", Vector3(1, 0, 0)), "bad_args", "an item that places no station is refused")
	assert_eq(_place(r, "p1", "Forge", Vector3(50, 0, 0)), "far", "out of reach is refused")
	assert_eq(_place(r, "p1", "Forge", Vector3(1, 0, 0), 3), "", "with the item it places")
	assert_eq(int(_inv(r, "p1").get_item_count("Forge")), 0, "and consumes it")
	var all: Array = st.get_all_stations()
	assert_eq(all.size(), 1, "one station")
	if all.size() == 1:
		assert_eq(str(all[0]["type"]), "forge", "a forge")
		assert_eq(str(all[0]["owner"]), "p1", "owned by its placer")
		assert_eq(int(all[0]["rotation"]), 3, "turned as asked")
		assert_eq(all[0]["position"], st.snap_to_grid(AT + Vector3(1, 0, 0)), "at the offset from where the host knows p1 stands")
	assert_eq(_place(r, "p1", "Forge", Vector3(3, 0, 0)), "no_item", "a second placement without a second item is refused")
	_inv(r, "p2").add_item("Forge", 1)
	assert_eq(_place(r, "p2", "Forge", Vector3(1, 0, 0)), "blocked", "an occupied cell is refused")
	assert_eq(int(_inv(r, "p2").get_item_count("Forge")), 1, "and keeps the item")
	assert_eq(r["w"].resolve("place", { "item": "Forge", "ox": "x", "oy": 0, "oz": 0 }, "p2"), "bad_args", "a malformed offset is refused")
	_free_rig(r)

func _test_pick_up() -> void:
	var r := _rig()
	var st: StationSlice = r["st"]
	_inv(r, "p1").add_item("CarpentryBench", 1)
	assert_eq(_place(r, "p1", "CarpentryBench", Vector3(1, 0, 0)), "", "p1 places a bench")
	var id := str(st.get_all_stations()[0]["id"])
	r["w"]._last_pick.clear()
	assert_eq(r["w"].resolve("pick_up", { "id": id }, "p2"), "not_owner", "another player is refused")
	r["pos"]["p1"] = AT + Vector3(30, 0, 0)
	r["w"]._last_pick.clear()
	assert_eq(r["w"].resolve("pick_up", { "id": id }, "p1"), "far", "the owner out of reach is refused")
	assert_eq(st.get_all_stations().size(), 1, "the bench still stands")
	r["pos"]["p1"] = AT
	r["w"]._last_pick.clear()
	assert_eq(r["w"].resolve("pick_up", { "id": id }, "p1"), "", "the owner within reach picks it up")
	assert_eq(st.get_all_stations().size(), 0, "it is gone")
	assert_eq(int(_inv(r, "p1").get_item_count("CarpentryBench")), 1, "and its item is back in the pack")
	r["w"]._last_pick.clear()
	assert_eq(r["w"].resolve("pick_up", { "id": id }, "p1"), "no_station", "a station that is gone cannot be picked up")
	var npc := st.place_station("forge", Vector3(40.5, 2.0, 40.5))
	r["pos"]["p1"] = Vector3(40.5, 2.0, 40.5)
	r["w"]._last_pick.clear()
	assert_eq(r["w"].resolve("pick_up", { "id": npc }, "p1"), "not_owner", "a station nobody owns (a village's) cannot be picked up")
	assert_eq(StationWiring.pickup_refusal({ "owner": "p1", "position": Vector3.ZERO }, "p1", null, 4.0), "far", "an unknown position fails closed")
	_free_rig(r)

## Phase 391 — p1 founds a clan, p2 places a chest and a door for it and leaves.
func _test_clan_lock_leaver() -> void:
	var r := _rig()
	var st: StationSlice = r["st"]
	r["reg"].ensure_player("p3")
	var clans := ClanSlice.new()
	clans.registry = r["reg"]
	clans.now_sec = func() -> float: return 1000000.0
	clans.mono_sec = func() -> float: return 1000000.0
	add_child(clans)
	clans.found("p1", "Oakhold")
	for p in ["p2", "p3"]:
		clans.invite("p1", p)
		assert_eq(clans.join(p, "clan_1"), "", "%s joins" % p)
	assert_eq(clans.set_role("p1", "p3", "guest"), "", "p3 is a guest")
	var c := ChestSlice.new()
	c.registry = r["reg"]
	c.clans = clans
	c.position_of = r["w"].position_of
	c.build_mode_of = func(_pid: String) -> String: return "clan"
	add_child(c)
	r["root"]._chests = c
	var spilled: Array = []
	c.spill = func(item: String, qty: int, _at: Vector3) -> void: spilled.append([item, qty])
	var gone := func(id: String) -> void: c.forget(id)
	GameBus.station_removed.connect(gone)
	var chest := st.place_station("chest", AT + Vector3(1, 0, 0), "p2")
	var door := st.place_station("door", AT + Vector3(-1, 0, 0), "p2")
	for id: String in [chest, door]:
		assert_true(c.register(id, str(st.get_station(id)["type"]), st.get_station(id)["position"], "p2"), "p2 places %s for the clan" % id)
	_inv(r, "p2").add_item("Ferrite", 5)
	assert_eq(c.open("p2", chest), "", "a member opens it")
	assert_eq(c.put("p2", chest, "Ferrite", 5), "", "and stocks it")
	assert_eq(c.open("p2", door), "", "and passes the door")
	assert_eq(c.open("p2", chest), "", "the chest is open again")
	assert_eq(r["w"].owned_count("p2"), 2, "both count as p2's placements")
	assert_eq(_pick(r, "p3", chest), "clan_role", "a guest's role does not take a clan chest down")
	assert_eq((r["w"]._owned_by_player().get("p2", []) as Array).size(), 2, "and p2's map marks both")
	r["w"].wire(r["root"])
	r["w"]._own_dirty = false
	assert_eq(clans.leave("p2"), "", "p2 leaves with the chest open")
	assert_true(r["w"]._own_dirty, "leaving has p2's map list looked at again")
	assert_false(r["w"]._owned_by_player().has("p2"), "which no longer holds the clan's chest and door")
	r["w"].unwire()
	assert_eq(c.take("p2", chest, "Ferrite", 1), "locked", "nothing more comes out")
	assert_eq(c.view("p2"), {}, "nor is its stock shown")
	c.tick(0.1)
	assert_eq(c.open_of("p2"), "", "and its window closes")
	assert_eq(c.open("p2", chest), "locked", "the former member cannot open the chest")
	assert_eq(c.set_mode("p2", chest, "everyone"), "not_owner", "nor change who may")
	assert_eq(c.open("p2", door), "locked", "nor pass the door")
	assert_eq(_pick(r, "p2", chest), "not_owner", "nor pick the chest up")
	assert_eq(_pick(r, "p2", door), "not_owner", "nor the door")
	assert_true(st.get_all_stations().size() == 2 and spilled.is_empty(), "both still stand and nothing spilled")
	assert_eq(r["w"].owned_count("p2"), 0, "and they no longer count against p2's cap")
	assert_eq(_pick(r, "p1", door), "", "the clan's founder takes the door down, though p2 placed it")
	assert_eq(int(_inv(r, "p1").get_item_count("Door")), 1, "and gets its item")
	assert_eq(_pick(r, "p1", chest), "", "and the chest")
	assert_eq(spilled, [["Ferrite", 5]], "which spills what it held")
	c.build_mode_of = Callable()
	var own := st.place_station("chest", AT + Vector3(1, 0, 0), "p1")
	c.register(own, "chest", AT + Vector3(1, 0, 0), "p1")
	assert_eq(_pick(r, "p3", own), "not_owner", "a member's private chest stays theirs alone")
	assert_eq(_pick(r, "p1", own), "", "and its owner picks it up")
	var lost := st.place_station("chest", AT + Vector3(1, 0, 0), "p2")
	c.register_clan_chest(lost, "chest", AT + Vector3(1, 0, 0), "clan_gone", {})
	assert_eq(_pick(r, "p3", lost), "", "an abandoned clan's chest keeps no one out")
	GameBus.station_removed.disconnect(gone)
	r["root"]._chests = null
	c.free()
	clans.free()
	_free_rig(r)

func _pick(r: Dictionary, pid: String, id: String) -> String:
	r["w"]._last_pick.clear()
	return r["w"].resolve("pick_up", { "id": id }, pid)

func _test_persistence() -> void:
	var st := StationSlice.new()
	add_child(st)
	st.placing_owner = "p1"
	st.placing_rotation = 1
	var id := st.place_station("forge", Vector3(2.5, 1.0, 2.5))
	st.placing_owner = ""
	st.placing_rotation = 0
	var data := st.get_station_data()
	var wire := st.get_station_data(false)
	st.apply_station_data(data)
	assert_eq(str(st.get_station(id).get("owner", "")), "p1", "the owner survives a save and load")
	assert_eq(int(st.get_station(id).get("rotation", 0)), 1, "and the rotation")
	assert_false((wire[0] as Dictionary).has("owner"), "a client's copy carries no owner")
	assert_eq(int(wire[0]["rot"]), 1, "but carries the rotation")
	st.apply_station_data([{ "id": "station_9", "type": "forge", "position": [0, 0, 0], "rot": 99, "owner": 5 }])
	assert_eq(int(st.get_station("station_9").get("rotation", -1)), 3, "a wild rotation is folded into 0..3")
	assert_eq(str(st.get_station("station_9").get("owner", "")), "", "a non-string owner is dropped")
	st.apply_station_entry({ "id": "station_12", "type": "forge", "position": [1, 0, 1], "rot": 2 })
	assert_eq(str(st.get_station("station_12").get("type", "")), "forge", "a synced entry is added")
	st.drop_synced("station_12")
	assert_true(st.get_station("station_12").is_empty(), "and a synced removal drops it")
	st.free()

func _test_hotbar_kind() -> void:
	assert_eq(Hotbar.kind_of("Forge", GameData.MATERIALS, ""), Hotbar.KIND_STATION, "a station item is a station box")
	assert_eq(Hotbar.kind_of("Thornwood", GameData.MATERIALS, ""), Hotbar.KIND_BLOCK, "a material is still a block")
	var p := PlayerSlice.new()
	add_child(p)
	GameBus.hotbar_station_selected.emit("Forge")
	assert_eq(p._station_placer.item, "Forge", "selecting a station box arms the player")
	GameBus.hotbar_station_selected.emit("Thornwood")
	assert_eq(p._station_placer.item, "", "selecting anything else disarms it")
	# A station item put into (or taken out of) the box already selected arms (or disarms) it without a re-select.
	var bar := Hotbar.new()
	add_child(bar)
	bar.select_slot(0)
	bar.assign(0, "Forge")
	assert_eq(p._station_placer.item, "Forge", "a station item assigned to the selected box arms the player")
	bar.assign(0, "Thornwood")
	assert_eq(p._station_placer.item, "", "and replacing it disarms the player")
	bar.free()
	p.free()

func _test_catalog() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var keys: Array = ["placing.ok.place", "placing.ok.pick_up", "hud.station_place"]
	for reason: String in StationWiring.REASONS:
		keys.append("placing.refused." + reason)
	for k: String in keys:
		for loc in cats:
			assert_true(str((cats[loc] as Dictionary).get(k, "")) != "", "%s has %s" % [loc, k])


## Phase 366 — a placed station is its placement item's model, not a coloured box: every crafting station type draws a
## model of its own (no two share one), foot on the ground; the ghost has the same shape; a slice without visuals (the
## headless server) keeps the box.
func _test_placed_models() -> void:
	var st := StationSlice.new()
	add_child(st)
	var seen := {}
	var benches := ["carpentry bench", "forge", "masonry bench", "writing station", "alchemy bench", "master forge",
		"arcane forge", "void-shielded workshop"]
	var x := 0.0
	for type in benches:
		var id := st.place_station(type, st.snap_to_grid(Vector3(x, 2.0, 0.0)))
		x += 6.0
		var marker := st._markers[id] as MeshInstance3D
		var model := marker.get_node_or_null(StationSlice.MODEL_NODE) as MeshInstance3D
		assert_true(model != null and model.mesh != null and not model.mesh is BoxMesh, "%s draws a model" % type)
		assert_true(marker.mesh == null, "%s: no box behind it" % type)
		if model != null and model.mesh != null:
			var aabb: AABB = model.mesh.get_aabb()
			assert_true(absf(aabb.position.y) < 0.05, "%s stands on its foot" % type)
			assert_eq(model.position, StationSlice.MODEL_FOOT, "%s: the foot is at the marker's floor" % type)
			assert_false(seen.has(model.mesh), "%s has a model of its own" % type)
			seen[model.mesh] = type
	st.show_preview("carpentry bench", Vector3(40.0, 2.0, 0.0), 0, "")
	assert_true(st._preview.mesh == st.station_model("carpentry bench"), "the ghost has the bench's own shape")
	st.free()
	var bare := StationSlice.new()
	bare.render_visuals = false
	add_child(bare)
	var id2 := bare.place_station("carpentry bench", Vector3(0.0, 2.0, 0.0))
	assert_true((bare._markers[id2] as MeshInstance3D).mesh is BoxMesh, "without visuals the marker is the box")
	bare.free()

## Phase 376 — the host tells each owner their own stations on the owner-only channel; the client's map marks them.
func _test_own_stations() -> void:
	var r := _rig()
	var root: GameRoot = r["root"]
	var reg: PlayerRegistry = r["reg"]
	var st: StationSlice = r["st"]
	var w: StationWiring = r["w"]
	reg._peer_ids[1] = "p1"
	reg._peer_ids[2] = "p2"
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var wire := MemoryTransport.new([1, 2])
	n.set_transport(wire)
	root._networking = n
	var sent := func() -> Array:   # [peer, own_stations] since the last look
		w.push_own_views()
		var out: Array = []
		for o: Dictionary in wire.outbox:
			if str(o["payload"].get("type", "")) == "own_state_synced" and (o["payload"]["data"] as Dictionary).has("own_stations"):
				out.append([int(o["peer_id"]), o["payload"]["data"]["own_stations"]])
		wire.outbox.clear()
		return out
	w.wire(root)
	var forge: String = st.place_station("forge", Vector3(4.5, 1.0, 4.5), "p1")
	st.place_station("carpentry bench", Vector3(8.5, 1.0, 4.5), "p1")
	st.place_station("bed", Vector3(12.5, 1.0, 4.5), "p1")
	st.place_station("masonry bench", Vector3(16.5, 1.0, 4.5), "p2")
	st.place_station("alchemy bench", Vector3(20.5, 1.0, 4.5), "host")
	var types := func(list: Array) -> Array:
		var t := list.map(func(e: Dictionary) -> String: return str(e["type"]))
		t.sort()
		return t
	var told: Array = sent.call()
	assert_eq(told.size(), 2, "each remote player is told once")
	var p1_list: Array = []
	for t: Array in told:
		if t[0] == 1:
			p1_list = t[1]
			assert_eq(types.call(t[1]), ["carpentry bench", "forge"], "p1 hears of both their benches")
			for e: Dictionary in t[1]:
				assert_eq(e.keys(), ["type", "position"], "a type and a position, no player id")
		else:
			assert_eq(types.call(t[1]), ["masonry bench"], "p2 only of their own")
	assert_eq(types.call(w.own_stations()), ["alchemy bench"], "the host's own player sees theirs")
	assert_eq((sent.call() as Array).size(), 0, "nothing changed: nothing is sent")
	st.remove_station(forge)
	var after: Array = sent.call()
	assert_eq(after.size(), 1, "a dismantle tells its owner alone")
	if after.size() == 1:
		assert_eq([after[0][0], types.call(after[0][1])], [1, ["carpentry bench"]], "without that bench")
	GameBus.player_joined.emit(2, "p2", true)
	after = sent.call()
	assert_true(after.size() == 1 and after[0][0] == 2, "a player who joins again is told again")
	w.unwire()
	# The client's side: the list and the bed become markers.
	root._is_client = true
	var bed_pos := { "chunk": Vector2i(0, 0), "local": Vector3(12.5, 1.0, 4.5) }
	root._bed_wiring._bed = bed_pos
	w.apply_own_view({ "own_stations": p1_list + [{ "type": "no such bench", "position": p1_list[0]["position"] }, { "type": "forge", "position": "here" }, 7] })
	assert_eq(types.call(w.own_stations()), ["carpentry bench", "forge"], "malformed and unknown entries are left out")
	var map: Control = preload("res://src/ui/map_window.gd").new()
	map.size = Vector2(400, 400)
	add_child(map)
	var mini := Minimap.new()
	add_child(mini)
	w.attach_map(map, mini)
	var marks: Array = map.own_markers(map.size)
	assert_eq(types.call(marks), ["bed", "carpentry bench", "forge"], "one marker per own station and the bed")
	assert_eq(marks.filter(func(m: Dictionary) -> bool: return m["bed"]).size(), 1, "the bed has its own look")
	for m: Dictionary in marks:
		assert_true(FileAccess.file_exists(AssetOverlay.resolve_path("icons/items/%s.png.raw" % m["item"])), "%s has its icon" % m["type"])
	assert_eq(map.own_place_at(marks[-1]["pos"] if marks[-1]["inside"] else Vector2(9999, 9999)) != "", bool(marks[-1]["inside"]), "hovering a marker names it")
	var sig: Array = map.redraw_signature()
	w.apply_own_view({ "own_stations": [] })
	assert_true(map.redraw_signature() != sig, "a changed list redraws the map")
	assert_eq(mini.bed_marker(Vector2(100, 100)), {}, "no minimap marker before the player is placed")
	mini._player_chunk = Vector2i(0, 0)
	mini._player_pos = Vector2(1.0, 1.0)
	assert_false(mini.bed_marker(Vector2(100, 100)).is_empty(), "the minimap marks the bed")
	root._bed_wiring._bed = {}
	assert_eq(mini.bed_marker(Vector2(100, 100)), {}, "and nothing without one")
	map.free()
	mini.free()
	n.free()
	_free_rig(r)
