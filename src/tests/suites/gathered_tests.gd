extends "res://src/tests/test_support.gd"
## Phase 372 — everything a player gathers shows in the chat: each gathering work tells its owner once what was banked
## and what did not fit, the owner's chat shows it as one line, and nobody else hears of it.

const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const Gathered := preload("res://src/chat/gathered.gd")
const GameSettings := preload("res://src/core/game_settings.gd")
const FishingSlice := preload("res://src/world/fishing_slice.gd")
const I18n := preload("res://src/core/i18n.gd")

const AIM := Vector3(16.25, 2.0, 16.25)

func register() -> void:
	_run_test("gathered: a dig tells its owner once what was banked; a full pack's rest is dropped", _test_dig)
	_run_test("gathered: a mined slab tells its loose stone, kept or left", _test_loose_stone)
	_run_test("gathered: a felled tree tells wood and branches", _test_fell)
	_run_test("gathered: a pickup tells the item taken, on this machine and for a peer", _test_pickup)
	_run_test("gathered: a harvest tells what went in the pack and what fell beside the body", _test_harvest)
	_run_test("gathered: a catch tells the fish, a full pack the lost one", _test_catch)
	_run_test("gathered: a craft tells nothing", _test_craft)
	_run_test("gathered: the line is a key and params in every locale, and the setting turns it off", _test_line)
	_run_test("gathered: the host sends it to the gatherer's peer alone", _test_owner_only)
	_run_test("gathered: a client shows only a clean packet", _test_client_packet)

var _heard: Array = []

func _hear(pid: String, work: String, items: Dictionary, dropped: Dictionary) -> void:
	_heard.append([pid, work, items, dropped])

## Every `items_gathered` emitted while `act` runs.
func _during(act: Callable) -> Array:
	_heard = []
	GameBus.items_gathered.connect(_hear)
	act.call()
	GameBus.items_gathered.disconnect(_hear)
	return _heard

func _registry() -> PlayerRegistry:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	for p in ["p1", "p5"]:
		reg.ensure_player(p)
	return reg

## Save almost a whole item of every loose material for `pid`, so the next slab dug completes one.
func _near_whole_item(v: Node, pid: String) -> void:
	for m in GameData.MATERIALS:
		if VoxelDig.unit_cells(str(m)) > 1.0:
			v._edit._dig.keep_remainder(pid, str(m), 0.999)

func _test_dig() -> void:
	var v := VoxelSlice.new()
	add_child(v)
	v._edit.brush_enabled = true
	v.build_chunk(Vector2i.ZERO, _flat_heightmap(2.0))
	var inv := InventorySlice.new()
	add_child(inv)
	v.inventory_slice = inv
	inv.add_item("StonePick", 1)
	_rig_hand(inv, "StonePick")
	var before: Dictionary = inv.get_contents().duplicate()
	_near_whole_item(v, "p1")   # Phase 370: a part item gathers nothing yet; the saved slabs make this dig one whole item
	var heard := _during(func() -> void: assert_true(bool(v.mine_block(AIM, Vector3.UP, "p1").get("success", false)), "the dig lands"))
	assert_eq(heard.size(), 1, "one dig, one event")
	if heard.size() == 1:
		assert_eq([heard[0][0], heard[0][1]], ["p1", "dig"], "to the digger, as a dig")
		assert_false((heard[0][2] as Dictionary).is_empty(), "something was banked")
		var now: Dictionary = inv.get_contents()
		for id in heard[0][2]:
			assert_eq(int(heard[0][2][id]), int(now.get(id, 0)) - int(before.get(id, 0)), "%s: the count banked" % id)
	inv.consume_items(heard[0][2] if heard.size() == 1 else {})
	inv._max_slots = inv.get_total_slots_used()   # no room for a new stack
	_near_whole_item(v, "p1")
	heard = _during(func() -> void: v.mine_block(AIM + Vector3(4.0, 0.0, 4.0), Vector3.UP, "p1"))
	assert_eq(heard.size(), 1, "a full pack's dig is told too")
	if heard.size() == 1:
		assert_true((heard[0][2] as Dictionary).is_empty(), "nothing banked")
		assert_false((heard[0][3] as Dictionary).is_empty(), "the rest is reported as dropped")
	inv.free()
	v.free()

## A pack with room for everything but a loose stone.
class NoStoneRoom extends InventorySlice:
	func add_item(item_id: String, quantity: int, durabilities: Array = [], quality: String = "") -> bool:
		return item_id != "LooseStone" and super(item_id, quantity, durabilities, quality)

func _test_loose_stone() -> void:
	for room: bool in [true, false]:
		var v := _make_voxel()
		var inv: InventorySlice = InventorySlice.new() if room else NoStoneRoom.new()
		add_child(inv)
		inv._max_weight = 1.0e9
		v.inventory_slice = inv
		inv.add_item("StoneShovel", 1)
		inv.add_item("StonePick", 1)
		var hand := _rig_hand(inv, "StoneShovel")
		var told := 0
		var mines := 0
		var heard := _during(func() -> void:
			for _i in 48:
				var at := Vector3(16.0, v.get_voxel_height_at(Vector2(16.0, 16.0)), 16.0)
				if not bool(v.mine_block(at).get("success", false)):
					hand["item"] = "StonePick" if hand["item"] == "StoneShovel" else "StoneShovel"
					if not bool(v.mine_block(at).get("success", false)):
						break)
		for h: Array in heard:
			mines += 1
			told += int((h[2 if room else 3] as Dictionary).get("LooseStone", 0))
			assert_false((h[3 if room else 2] as Dictionary).has("LooseStone"), "a loose stone is told on one side only")
			assert_false((h[2] as Dictionary).is_empty(), "the rock itself is banked")
		assert_true(told > 0, "a loose stone is told as %s (%d in %d mines)" % ["banked" if room else "dropped", told, mines])
		if room:
			assert_eq(told, inv.get_item_count("LooseStone"), "as many as the pack holds")
		v.free()
		inv.free()

func _test_fell() -> void:
	var reg := _registry()
	var t := _make_tree_slice()
	t.player_registry = reg
	var inv: Node = reg.get_inventory("p1")
	inv.add_item("CarpenterAxe", 1)
	_rig_hand(inv, "CarpenterAxe")
	t.spawn_for_chunk(Vector2i(0, 0))
	var c: Dictionary = {}
	var tid := str(t.get_all_trees()[0]["tree_id"])
	var heard := _during(func() -> void: c.merge(t.chop_tree(tid, "p1")))
	assert_true(bool(c.get("success", false)), "the tree falls (%s)" % str(c.get("reason", "")))
	assert_eq(heard.size(), 1, "one tree, one event")
	if heard.size() == 1:
		assert_eq([heard[0][0], heard[0][1]], ["p1", "fell"], "to the feller")
		assert_true((heard[0][2] as Dictionary).has(str(c["wood"])), "it names the wood")
		for id in heard[0][2]:
			assert_eq(int(heard[0][2][id]), inv.get_item_count(id), "%s: the count banked" % id)
	t.free()
	reg.free()

func _host_rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	root._is_client = false
	var reg := _registry()
	reg.is_authoritative = true
	reg._peer_ids[1] = "p1"
	reg._peer_ids[5] = "p5"
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var transport := MemoryTransport.new([1, 5])
	n.set_transport(transport)
	n.remember_player_state(5, Vector3(0.0, 1.0, 0.0))
	transport.outbox.clear()
	var loot := LootSlice.new()
	add_child(loot)
	root._registry = reg
	root._networking = n
	root._loot = loot
	root._peer_wiring.root = root
	root._loot_wiring.root = root
	return { "root": root, "reg": reg, "n": n, "loot": loot, "wire": transport }

func _free_host_rig(r: Dictionary) -> void:
	r["loot"].free()
	r["n"].free()
	r["reg"].free()
	r["root"].free()

func _test_pickup() -> void:
	var r := _host_rig()
	var theirs: String = r["loot"].spawn_pickup("Thornwood", 2, Vector3(1.0, 1.0, 0.0))
	var heard := _during(func() -> void: r["root"]._loot_wiring.on_pickup_intent(theirs, "p5"))
	assert_eq(heard, [["p5", "pickup", { "Thornwood": 2 }, {}]], "a peer's pickup is one event to that peer's player")
	var inv := InventorySlice.new()
	inv.owner_id = ""
	add_child(inv)
	inv.loot_slice = r["loot"]
	var mine: String = r["loot"].spawn_pickup("Thornwood", 3, Vector3.ZERO)
	heard = _during(func() -> void: GameBus.pickup_requested.emit(mine))
	assert_eq(heard, [["", "pickup", { "Thornwood": 3 }, {}]], "this machine's own pickup is one event to its own player")
	inv.free()
	_free_host_rig(r)

func _test_harvest() -> void:
	for full: bool in [false, true]:
		var gr: Node = GameRoot.new()
		gr._registry = PlayerRegistry.new()
		gr._registry.local_player_id = "p1"
		var inv := InventorySlice.new()
		add_child(inv)
		gr._inventory = inv
		gr._registry.set_inventory("p1", inv)
		var loot := LootSlice.new()
		add_child(loot)
		gr._loot = loot
		var sl := CarcassSlice.new()
		add_child(sl)
		gr._carcass = sl
		gr._carcass_wiring.position_probe = func(_pid: String) -> Vector3: return Vector3(1, 0, 0)
		gr._carcass_wiring.wire(gr)
		var cid: String = sl.create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
		inv.add_item("SkinningKnife", 1)
		_rig_hand(inv, "SkinningKnife")
		for e: Dictionary in sl._carcasses[cid]["entries"]:
			e["chance"] = 1.0
		gr._registry.add_skill_xp("p1", "Skinning", 100000)
		if full:
			inv._max_slots = inv.get_total_slots_used()
		var heard := _during(func() -> void:
			GameBus.harvest_intent.emit(cid, "p1")
			gr._carcass_wiring.tick(CarcassRules.rule_f("harvestSeconds", 4.0) + 0.1))
		assert_eq(heard.size(), 1, "one harvest, one event (full %s)" % full)
		if heard.size() == 1:
			assert_eq([heard[0][0], heard[0][1]], ["p1", "harvest"], "to the harvester")
			var got: Dictionary = heard[0][3 if full else 2]
			assert_false(got.is_empty(), "what the body gave is named")
			assert_true((heard[0][2 if full else 3] as Dictionary).is_empty(), "all of it %s" % ("beside the body" if full else "in the pack"))
			for id in got:
				assert_eq(inv.get_item_count(id), 0 if full else int(got[id]), "%s: the pack agrees" % id)
		gr._carcass_wiring.unwire()
		sl.free()
		loot.free()
		inv.free()
		gr._registry.free()
		gr.free()

func _test_catch() -> void:
	var reg := _registry()
	var inv: Node = reg.get_inventory("p1")
	inv.add_item("WoodenRod", 1)
	_rig_hand(inv, "WoodenRod")
	var s := FishingSlice.new()
	s.registry = reg
	s.position_of = func(_pid: String) -> Variant: return Vector3.ZERO
	s.water_kind_of = func(_x: float, z: float) -> String: return "river" if z < -2.0 else ""
	var clock := { "t": 100.0 }
	s.mono_sec = func() -> float: return float(clock["t"])
	s.roll = func() -> float: return 0.0
	add_child(s)
	assert_eq(s.cast("p1", 0.0, -5.0), "", "the line is out")
	var heard := _during(func() -> void: s.tick(60.0))
	assert_eq(heard.size(), 1, "one catch, one event")
	if heard.size() == 1:
		assert_eq([heard[0][0], heard[0][1]], ["p1", "fish"], "to the angler")
		for id in heard[0][2]:
			assert_eq(int(heard[0][2][id]), inv.get_item_count(id), "%s: the count banked" % id)
		inv.consume_items(heard[0][2])
	inv._max_slots = inv.get_total_slots_used()
	clock["t"] += 60.0
	assert_eq(s.cast("p1", 0.0, -5.0), "", "a second cast with a full pack")
	# #1024 — the lost fish is one line, and one that turning the gathered lines off does not lose.
	var root := GameRoot.new()
	var told: Array = []
	var on_message := func(key: String, args: Array, pid: String) -> void: told.append([key, args, pid])
	GameBus.system_message.connect(on_message)
	GameBus.fish_resolved.connect(root._fishing_wiring._on_resolved)
	heard = _during(func() -> void: s.tick(60.0))
	GameBus.fish_resolved.disconnect(root._fishing_wiring._on_resolved)
	GameBus.system_message.disconnect(on_message)
	root.free()
	assert_eq(heard.size(), 0, "a catch with no room gathers nothing")
	assert_eq(told.size(), 1, "its angler reads one line (%s)" % str(told))
	if told.size() == 1:
		assert_eq([told[0][0], told[0][2]], ["fish.refused.full", "p1"], "the refusal, to the angler alone")
		var clean: Dictionary = I18nScript.sanitize_msg(told[0][0], told[0][1])
		assert_eq([clean["key"], clean["args"]], [told[0][0], told[0][1]], "a client takes it off the wire as sent")
		var name_of := RegEx.create_from_string("[A-Za-z]+(?=\\*)").search(str(told[0][1][0]))
		assert_true(name_of != null and I18nScript.render(clean).contains(I18nScript.content("item", name_of.get_string())), "naming the fish: %s" % I18nScript.render(clean))
	s.free()
	reg.free()

func _test_craft() -> void:
	var reg := _registry()
	var crafting := CraftingSlice.new()
	add_child(crafting)
	crafting.player_registry = reg
	reg.get_inventory("p1").add_item("Duskfiber", 4)
	var res: Dictionary = {}
	var heard := _during(func() -> void: res.merge(crafting.craft("RecipeNoviceTunic", "p1")))
	assert_true(bool(res.get("success", false)), "the tunic is made (%s)" % str(res.get("reason", "")))
	assert_eq(heard, [], "and nothing counts as gathered")
	crafting.free()
	reg.free()

func _test_line() -> void:
	var was: Variant = GameSettings.get_value("gather_lines")
	assert_eq(GameSettings.SPEC["gather_lines"]["default"], true, "on by default")
	GameSettings.set_value("gather_lines", true, null, false, false)
	var chat := ChatSlice.new()
	add_child(chat)
	Gathered.tell("", "dig", { "Thornwood": 4, "LooseStone": 1, "Ferrite": 0 })
	Gathered.tell("p5", "dig", { "Thornwood": 9 })
	Gathered.tell("", "dig", {}, {})
	var lines: Array = chat.lines()
	assert_eq(lines.size(), 1, "one work is one line, another player's and an empty one are none")
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for loc: String in cats:
		for key in ["chat.gathered", "chat.gathered.line", "chat.gathered.dropped", "chat.gathered.partial", "options.gather_lines"]:
			assert_true(str(cats[loc].get(key, "")) != "", "%s has %s" % [loc, key])
	if lines.size() == 1:
		assert_eq(str(lines[0]["msg"]["key"]), "chat.gathered.line", "stored as a key")
		var shown := str(I18n.resolve_arg(lines[0]["msg"]["args"][0]))
		var want := ", ".join([I18n.t("chat.gathered", [4, I18n.content("item", "Thornwood")]), I18n.t("chat.gathered", [1, I18n.content("item", "LooseStone")])])
		assert_eq(shown, want, "with every item's count and name")
	assert_eq(Gathered.message({}, { "LooseStone": 1 })["key"], "chat.gathered.dropped", "nothing fitted")
	assert_eq(Gathered.message({ "LooseStone": 1 }, { "LooseStone": 2 })["key"], "chat.gathered.partial", "a part fitted")
	GameSettings.set_value("gather_lines", false, null, false, false)
	Gathered.tell("", "dig", { "Thornwood": 4 })
	assert_eq(chat.lines().size(), 1, "the setting off adds no line")
	GameSettings.set_value("gather_lines", was, null, false, false)
	chat.free()

func _test_owner_only() -> void:
	var r := _host_rig()
	var send := func(pid: String) -> Array:
		r["wire"].outbox.clear()
		r["root"]._loot_wiring._on_items_gathered(pid, "dig", { "LooseStone": 2 }, { "Thornwood": 1 })
		return (r["wire"].outbox as Array).filter(func(o: Dictionary) -> bool: return str(o["payload"].get("type", "")) == "gathered")
	var out: Array = send.call("p5")
	assert_eq(out.size(), 1, "one packet")
	if out.size() == 1:
		assert_eq(int(out[0]["peer_id"]), 5, "to the gatherer's peer, not to the other one")
		assert_eq([out[0]["payload"]["work"], out[0]["payload"]["items"], out[0]["payload"]["dropped"]], ["dig", { "LooseStone": 2 }, { "Thornwood": 1 }], "with what was banked and dropped")
	assert_eq((send.call("host") as Array).size(), 0, "the host's own player needs no packet")
	assert_eq((send.call("nobody") as Array).size(), 0, "nor does a player who is away")
	r["root"]._is_client = true
	assert_eq((send.call("p5") as Array).size(), 0, "a client sends none")
	_free_host_rig(r)

func _test_client_packet() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.CLIENT
	var many := {}
	for id in GameData.ITEMS.keys().slice(0, Gathered.MAX_KINDS + 5):
		many[id] = 1
	var heard := _during(func() -> void:
		n._route_h2c({ "type": "gathered", "work": "dig", "items": { "LooseStone": 2.0, "NoSuchItem": 3, "Thornwood": -1 }, "dropped": { "Thornwood": 1 } })
		n._route_h2c({ "type": "gathered", "work": "steal", "items": { "LooseStone": 2 }, "dropped": {} })
		n._route_h2c({ "type": "gathered", "work": ["dig"], "items": { "LooseStone": 2 } })
		n._route_h2c({ "type": "gathered", "work": "dig", "items": "LooseStone", "dropped": 4 })
		n._route_h2c({ "type": "gathered", "work": "dig", "items": { "LooseStone": NAN } })
		n._route_h2c({ "type": "gathered", "work": "dig", "items": many }))
	assert_eq(heard.size(), 2, "malformed packets show nothing")
	if heard.size() == 2:
		assert_eq(heard[0], ["", "dig", { "LooseStone": 2 }, { "Thornwood": 1 }], "known ids with real counts, as this machine's own")
		assert_eq((heard[1][2] as Dictionary).size(), Gathered.MAX_KINDS, "the kinds are bounded")
	heard = _during(func() -> void: n._route_h2c({ "type": "gathered", "work": "harvest", "items": { "raw_boar_meat": 2, "boar_hide": 1 } }))
	assert_eq(heard, [["", "harvest", { "raw_boar_meat": 2, "boar_hide": 1 }, {}]], "a creature's raw drops are known by their names")
	n._role = NetworkingSlice.Role.HOST
	heard = _during(func() -> void: n._route_h2c({ "type": "gathered", "work": "dig", "items": { "LooseStone": 2 } }))
	assert_eq(heard, [], "a host takes none")
	n.free()
