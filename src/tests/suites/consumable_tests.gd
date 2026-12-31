extends "res://src/tests/test_support.gd"
## Phase 341 — eating and drinking: the pure rules over the fabric's `Consumables` table.

const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")
const ConsumableSlice := preload("res://src/inventory/consumable_slice.gd")
const ConsumableWiring := preload("res://src/inventory/consumable_wiring.gd")
const Hotbar := preload("res://src/ui/hotbar.gd")
const UiScript := preload("res://src/ui/ui_slice.gd")
const I18n := preload("res://src/core/i18n.gd")
const InteractInput := preload("res://src/player/interact_input.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const PlayerRules := preload("res://src/core/player_rules.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")

func register() -> void:
	_run_test("consumables: each edible item's use gives its fabric row's effect", _test_effects)
	_run_test("consumables: spoiled food, a cooldown and a thing that is no food are refused with a key; a broken potion poisons", _test_refusals)
	_run_test("consumables: an effect over time adds up to its amount however it is sliced", _test_over_time)
	_run_test("consumables: the host refuses what is not held, no food, too fast, or from a body that is down, and consumes nothing", _test_host_refusals)
	_run_test("consumables: an accepted use takes one unit and heals by the fabric amount, capped", _test_host_heals)
	_run_test("consumables: a heal over time ends on death, and a regen factor lasts its seconds", _test_host_over_time)
	_run_test("consumables: the wire keeps a checked packet and drops a bad one; the HUD line is localized", _test_wire_and_hud)
	_run_test("consumables: food and drink offer Use in the inventory", _test_ui)
	_run_test("consumables: the use key ignores the lock chords, an emptied food box stays, and eating toasts", _test_key_box_toast)
	_run_test("consumables: a food box stays when its last unit is eaten, and empties when it is sold or stored (#1011)", _test_food_box)
	_run_test("consumables: a focused window takes the use key, and a rod is not cast by the lock chords (#1011)", _test_key_guards)
	_run_test("consumables: a peer never hurt is as full as its own bar says, after a join and after a Vitality point (#1011)", _test_full_health)
	_run_test("consumables: a raw fish cooks at a hearth and nowhere else", _test_cooking)

func _table() -> Dictionary:
	return GameData.WORLD_SYSTEMS["Consumables"].get("effects")

func _test_effects() -> void:
	assert_true(_table().size() >= 5, "rations, a potion and the fish")
	for item in _table():
		var row: Dictionary = _table()[item]
		assert_true(GameData.ITEMS.has(item) and ConsumableRules.is_edible(item), "%s is an item and edible" % item)
		var got := ConsumableRules.use(item, false, {}, 0.0)
		assert_eq([got["reason"], got["use"], got["effect"]], ["", row["use"], row["effect"]], "%s does what its row says" % item)
		assert_true(ConsumableRules.cooldown_of(str(got["cooldown_kind"])) > 0.0, "%s starts a cooldown" % item)

func _test_refusals() -> void:
	assert_eq(ConsumableRules.use("Forge", false, {}, 0.0)["reason"], ConsumableRules.REASON_NOT_EDIBLE, "a forge is no food")
	assert_eq(ConsumableRules.use("FieldRations", true, {}, 0.0)["reason"], ConsumableRules.REASON_SPOILED, "spoiled rations")
	var bad := ConsumableRules.use("AlchemyPotion", true, {}, 0.0)
	assert_eq([bad["reason"], bad["effect"]["kind"]], ["", "poison"], "a broken potion is drunk, and poisons")
	assert_true(ConsumableRules.health_between(bad["effect"], 0.0, 999.0) < 0.0, "which costs health")
	var ready := { "heal": 15.0 }
	assert_eq(ConsumableRules.use("RiverTrout", false, ready, 14.9)["reason"], ConsumableRules.REASON_COOLDOWN, "a second bite too soon")
	assert_eq(ConsumableRules.use("AlchemyPotion", true, ready, 14.9)["reason"], ConsumableRules.REASON_COOLDOWN, "the clock is the kind's, whatever the item")
	assert_eq(ConsumableRules.use("RiverTrout", false, ready, 15.0)["reason"], "", "and works again on time")
	assert_eq(ConsumableRules.use("FieldRations", false, ready, 0.0)["reason"], "", "another kind has its own clock")
	var catalog: Dictionary = I18n.parse_csv(I18n.CATALOG_PATH)["catalog"]
	for key in [ConsumableRules.REASON_NOT_EDIBLE, ConsumableRules.REASON_SPOILED, ConsumableRules.REASON_COOLDOWN]:
		for loc in ["en", "pt_BR"]:
			assert_true(str((catalog[loc] as Dictionary).get(key, "")) != "", "%s in %s" % [key, loc])

func _test_over_time() -> void:
	var hot := { "kind": "heal_over_time", "amount": 20.0, "seconds": 20.0 }
	var sum := 0.0
	var at := 0.0
	while at < 30.0:
		sum += ConsumableRules.health_between(hot, at, at + 0.7)
		at += 0.7
	assert_true(absf(sum - 20.0) < 0.0001, "20 health over 20 s in 0.7 s steps (%f)" % sum)
	assert_eq(ConsumableRules.health_between({ "kind": "heal", "amount": 5.0 }, 0.0, 0.0), 5.0, "a heal is all at once")
	assert_eq(ConsumableRules.health_between({ "kind": "heal", "amount": 5.0 }, 0.1, 9.0), 0.0, "and only once")
	var regen := { "kind": "regen", "factor": 3.0, "seconds": 10.0 }
	assert_eq([ConsumableRules.regen_factor(regen, 9.9), ConsumableRules.regen_factor(regen, 10.0), ConsumableRules.regen_factor(hot, 1.0)], [3.0, 1.0, 1.0],
		"a regen factor lasts its seconds")
	assert_eq([ConsumableRules.remaining(hot, 5.0), ConsumableRules.remaining(hot, 25.0)], [15.0, 0.0], "the seconds left")

## A host with one eater "p1" of 100 health at `hp`, whose body, pack and clock the test holds.
func _rig(hp: float) -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	var body := { "hp": hp, "up": true, "t": 100.0 }
	var s := ConsumableSlice.new()
	s.inventory_for = func(pid: String) -> Node: return reg.get_inventory(pid)
	s.is_up = func(_pid: String) -> bool: return bool(body["up"])
	s.heal = func(_pid: String, amount: float) -> void: body["hp"] = minf(float(body["hp"]) + amount, 100.0)
	s.hurt = func(_pid: String, amount: float) -> void: body["hp"] = float(body["hp"]) - amount
	s.clock = func() -> float: return float(body["t"])
	return { "reg": reg, "slice": s, "body": body, "inv": reg.get_inventory("p1") }

func _test_host_refusals() -> void:
	var rig := _rig(50.0)
	var s: RefCounted = rig["slice"]
	var inv: Node = rig["inv"]
	var body: Dictionary = rig["body"]
	inv.add_item("Thornwood", 1)
	assert_eq(s.use("p1", "CookedFish")["reason"], ConsumableSlice.REASON_NOT_HELD, "none in the pack")
	assert_eq(s.use("p1", "CookedFish")["reason"], ConsumableSlice.REASON_RATE, "a second intent at once")
	body["t"] += 1.0
	assert_eq(s.use("p1", "Thornwood")["reason"], ConsumableRules.REASON_NOT_EDIBLE, "wood is no food")
	inv.add_item("CookedFish", 2)
	body["t"] += 1.0
	body["up"] = false
	assert_eq(s.use("p1", "CookedFish")["reason"], ConsumableSlice.REASON_DOWN, "a body that is down cannot eat")
	assert_eq([inv.get_item_count("Thornwood"), inv.get_item_count("CookedFish"), body["hp"]], [1, 2, 50.0], "no refusal took or healed anything")
	for key: String in [ConsumableSlice.REASON_RATE, ConsumableSlice.REASON_NOT_HELD, ConsumableSlice.REASON_DOWN,
			"hud.use.eat", "hud.use.drink", "hud.use.poisoned", "ui.use"]:
		assert_true(I18n.has_key(key), "%s has a catalog key" % key)
	(rig["reg"] as Node).free()

func _test_host_heals() -> void:
	var rig := _rig(50.0)
	var s: RefCounted = rig["slice"]
	var inv: Node = rig["inv"]
	var body: Dictionary = rig["body"]
	inv.add_item("CookedFish", 3)
	var amount := float(_table()["CookedFish"]["effect"]["amount"])
	assert_true(amount > float(_table()["RiverTrout"]["effect"]["amount"]), "cooking makes a fish worth more")
	assert_eq(s.use("p1", "CookedFish")["reason"], "", "a held fish is eaten")
	assert_eq([inv.get_item_count("CookedFish"), body["hp"]], [2, 50.0 + amount], "one fish, the fabric's health")
	body["t"] += 1.0
	assert_eq(s.use("p1", "CookedFish")["reason"], ConsumableRules.REASON_COOLDOWN, "a second bite too soon")
	assert_eq(inv.get_item_count("CookedFish"), 2, "costs no fish")
	body["t"] += ConsumableRules.cooldown_of("heal")
	s.tick()
	s.is_full = func(_pid: String) -> bool: return float(body["hp"]) >= 100.0
	body["hp"] = 100.0
	assert_eq(s.use("p1", "CookedFish")["reason"], ConsumableSlice.REASON_FULL, "full health eats nothing")
	assert_eq(inv.get_item_count("CookedFish"), 2, "and keeps the fish")
	assert_true(I18n.has_key(ConsumableSlice.REASON_FULL), "with a catalog key")
	body["t"] += 1.0
	body["hp"] = 99.0
	assert_eq(s.use("p1", "CookedFish")["reason"], "", "and works again after the cooldown")
	assert_eq(body["hp"], 100.0, "health stops at the maximum")
	(rig["reg"] as Node).free()

func _test_host_over_time() -> void:
	var rig := _rig(10.0)
	var s: RefCounted = rig["slice"]
	var body: Dictionary = rig["body"]
	rig["inv"].add_item("FieldRations", 2)
	var row: Dictionary = _table()["FieldRations"]["effect"]
	assert_eq(s.use("p1", "FieldRations")["reason"], "", "a ration is eaten")
	assert_eq(body["hp"], 10.0, "it heals over time, not at once")
	body["t"] += float(row["seconds"]) * 0.5
	s.tick()
	assert_true(absf(float(body["hp"]) - 10.0 - float(row["amount"]) * 0.5) < 0.001, "half the time, half the health")
	body["up"] = false
	s.tick()
	assert_false(s.is_running("p1"), "death ends it")
	body["up"] = true
	var at_death: float = body["hp"]
	body["t"] += 5.0
	s.tick()
	assert_eq(body["hp"], at_death, "and a respawn does not bring it back")
	body["t"] += ConsumableRules.cooldown_of("heal_over_time")
	assert_eq(s.use("p1", "FieldRations")["reason"], "", "another ration")
	body["t"] += float(row["seconds"]) + 9.0
	s.tick()
	assert_true(absf(float(body["hp"]) - at_death - float(row["amount"])) < 0.001, "a late tick still gives exactly the whole amount")
	assert_false(s.is_running("p1"), "and the effect is over")
	assert_eq(s.regen_factor("p1"), 1.0, "no regen effect leaves rest as it was")
	s._running["p1"] = { "regen": { "effect": { "kind": "regen", "factor": 2.0, "seconds": 60.0 }, "since": body["t"], "applied": 0.0 } }
	assert_eq(s.regen_factor("p1"), 2.0, "a regen effect speeds up rest")
	body["t"] += 60.0
	assert_eq(s.regen_factor("p1"), 1.0, "for its seconds only")
	(rig["reg"] as Node).free()

func _test_wire_and_hud() -> void:
	assert_eq(ConsumableWiring.read_used({ "use": "eat", "kind": "heal_over_time", "seconds": 20 }), { "use": "eat", "kind": "heal_over_time", "seconds": 20.0 }, "a good packet")
	assert_eq(ConsumableWiring.read_used({ "use": "drink", "kind": "heal", "seconds": 0.0 })["kind"], "", "an instant effect has no HUD line")
	for bad: Dictionary in [{}, { "use": "fly" }, { "use": 3 }, { "use": "eat", "kind": [] }, { "use": "eat", "seconds": NAN }, { "use": "eat", "seconds": "9" }]:
		assert_true(ConsumableWiring.read_used(bad).is_empty(), "%s is dropped" % str(bad))
	assert_eq(ConsumableWiring.read_used({ "use": "eat", "kind": "regen", "seconds": 1e12 })["seconds"], ConsumableWiring.MAX_SECONDS, "a huge time is clamped")
	for kind: String in ConsumableWiring.EFFECT_KINDS:
		assert_true(I18n.has_key("hud.effect." + kind), "%s has a name" % kind)
		assert_true(ConsumableWiring.line_of(kind, 11.2).contains("12"), "%s shows its seconds, rounded up" % kind)

func _test_ui() -> void:
	assert_eq(UiScript.action_intent("CookedFish", "use"), { "signal": "use_item_intent", "args": ["CookedFish", ""] }, "Use sends the intent")
	var ui: Node = UiScript.new()
	var actions := func(item: String) -> Array: return ui.item_actions(item, {}).map(func(a: Dictionary) -> String: return str(a["action"]))
	assert_true(actions.call("CookedFish").has("use"), "food can be used")
	assert_true(actions.call("AlchemyPotion").has("use"), "and a potion")
	assert_false(actions.call("FerritePick").has("use"), "a pick cannot be eaten")
	var hint: String = Hotbar.hint_for("CookedFish", Hotbar.KIND_NONE)
	assert_true(hint.contains(I18n.content("item", "CookedFish")) and not hint.contains("CookedFish"), "the box names the food: %s" % hint)
	ui.free()

func _test_key_box_toast() -> void:
	var asked: Array = []
	var on_use := func() -> void: asked.append(true)
	GameBus.hotbar_use_requested.connect(on_use)
	var press: InputEventKey = null
	for e: InputEvent in InputMap.action_get_events(InputLabels.INTERACT):
		if e is InputEventKey:
			press = e.duplicate()
			break
	assert_true(press != null, "interact has a key")
	press.pressed = true
	for chord: String in ["shift_pressed", "ctrl_pressed"]:
		var held := press.duplicate() as InputEventKey
		held.set(chord, true)
		assert_false(InteractInput.try_use(held, true), "%s + interact does not eat" % chord)
	assert_eq(asked.size(), 0, "and asks for nothing")
	assert_true(InteractInput.try_use(press, true), "the bare key does")
	assert_eq(asked.size(), 1, "once")
	GameBus.hotbar_use_requested.disconnect(on_use)

	var bar: Array = Hotbar.fill(["CookedFish", "Thornwood"], {}, func(_id: String) -> bool: return false)
	assert_eq([bar[0], bar[1]], ["CookedFish", ""], "an eaten-up food keeps its box; a spent block does not")

	var ui: Node = UiScript.new()
	ui.push_toast("first")   # on screen, so what follows waits in the queue
	ui._on_system_notice("hud.use.refused.full", [], "")
	ui._on_system_notice("hud.carcass.nothing", [], "")
	assert_eq(ui.toast_queue(), [I18n.t("hud.use.refused.full")] as Array[String], "a use answer is a toast, other chat lines are not")
	ui.free()

func _test_food_box() -> void:
	var pack := { "CookedFish": 2, "Thornwood": 1 }
	var bar: Node = Hotbar.new()
	bar.save_path = ""
	bar.held_provider = func() -> Dictionary: return pack
	bar.slots = Hotbar.place(bar.slots, 0, "CookedFish")
	var fish := func() -> String: return str(bar.slots[0])
	bar.refresh()
	# Eaten: the last unit is asked for, then leaves the pack.
	bar.note_eating("CookedFish")
	assert_true(bar._eating.is_empty(), "eating one of two spends no box")
	pack["CookedFish"] = 1
	bar.refresh()
	bar.note_eating("CookedFish")
	pack.erase("CookedFish")
	bar.refresh()
	assert_eq(fish.call(), "CookedFish", "the last one eaten: the box waits for the next catch")
	bar.refresh()
	assert_eq(fish.call(), "CookedFish", "and goes on waiting")
	# Sold, traded or stored: nothing was asked.
	pack["CookedFish"] = 1
	bar.refresh()
	pack.erase("CookedFish")
	bar.refresh()
	assert_eq(fish.call(), "", "the last one sold frees the box for auto-fill")
	# A use the host refused, and the food sold long after it.
	pack["CookedFish"] = 1
	bar.slots = Hotbar.place(bar.slots, 0, "CookedFish")
	bar.refresh()
	bar.note_eating("CookedFish")
	bar._eating["CookedFish"] = int(bar._eating["CookedFish"]) - Hotbar.EATING_MS
	pack.erase("CookedFish")
	bar.refresh()
	assert_eq(fish.call(), "", "an old refused bite does not keep it")
	# A saved bar whose food was eaten up before the last session ended.
	bar.slots = Hotbar.place(bar.slots, 0, "CookedFish")
	bar.refresh()
	assert_eq(fish.call(), "CookedFish", "a loaded bar keeps the food it was saved with")
	bar.free()
	# Either machine's own use reaches the bar before the pack changes.
	var root := GameRoot.new()
	var ui: Node = UiScript.new()
	root._ui = ui
	ui.hotbar = Hotbar.new()
	ui.hotbar.held_provider = func() -> Dictionary: return { "CookedFish": 1 }
	root._is_client = true
	root._consumable_wiring.on_use_intent("CookedFish", "")
	assert_true(ui.hotbar._eating.has("CookedFish"), "the use intent tells the bar")
	ui.hotbar.free()
	ui.hotbar = null
	ui.free()
	root._ui = null
	root.free()

func _test_key_guards() -> void:
	var press := InputEventKey.new()
	press.keycode = KEY_E
	press.physical_keycode = KEY_E
	press.pressed = true
	var asked: Array = []
	var on_use := func() -> void: asked.append("use")
	var on_cast := func(action: String, _args: Dictionary, _pid: String) -> void: asked.append(action)
	GameBus.hotbar_use_requested.connect(on_use)
	GameBus.fish_intent.connect(on_cast)
	var body := PlayerSlice.new()
	body.window_focus_hold = true
	body._unhandled_input(press)
	assert_eq(asked, [], "with a window in focus E eats nothing")
	body.window_focus_hold = false
	body._unhandled_input(press)
	assert_eq(asked, ["use"], "a click back into the world gives E to the food again")
	asked.clear()
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("WoodenRod", 1)
	_rig_hand(inv, "WoodenRod")
	for chord: String in ["shift_pressed", "ctrl_pressed"]:
		var held := press.duplicate() as InputEventKey
		held.set(chord, true)
		assert_false(InteractInput.try_cast(held, true, inv, Vector2(0.0, -1.0)), "%s + interact casts no rod" % chord)
	assert_eq(asked, [], "and sends nothing")
	assert_true(InteractInput.try_cast(press, true, inv, Vector2(0.0, -1.0)), "the bare key casts")
	assert_eq(asked, ["cast"], "once")
	GameBus.hotbar_use_requested.disconnect(on_use)
	GameBus.fish_intent.disconnect(on_cast)
	inv.free()
	body.free()

func _test_full_health() -> void:
	var root := GameRoot.new()
	var reg := PlayerRegistry.new()
	reg.set_local_player("host")
	reg.ensure_player("p1")
	root._registry = reg
	assert_eq(reg.get_hp("p1"), -1.0, "the host has hurt nobody")
	assert_true(root._consumable_wiring.is_full("p1"), "so the peer is full")
	var rows: Array = reg.grant_skill_xp("p1", "Skinning", 100000)
	assert_true(rows.has("vitality") and reg.max_hp_of("p1") > PlayerRules.MAX_HP, "Vitality grew the maximum")
	assert_eq(reg.get_hp("p1"), PlayerRules.MAX_HP, "the peer stands at the maximum it had, as its bar shows")
	assert_false(root._consumable_wiring.is_full("p1"), "and may eat")
	reg.ensure_player("host")
	reg.grant_skill_xp("host", "Skinning", 100000)
	assert_eq(reg.get_hp("host"), -1.0, "the local body's health is its own to report")
	# A join: the snapshot names the full health of a peer with no number here.
	reg.get_record("p1")["hp"] = -1.0
	root._terrain = null
	var own: Dictionary = root._snapshot_wiring.snapshot_own_record("p1")
	assert_eq(float(own["player"]["hp"]), reg.max_hp_of("p1"), "a joining client is told its full health")
	reg.record_simulated_hp("p1", 12.0)
	assert_eq(float(root._snapshot_wiring.snapshot_own_record("p1")["player"]["hp"]), 12.0, "or the health it left with")
	root._registry = null
	reg.free()
	root.free()

func _test_cooking() -> void:
	for id: String in ["RecipeCookedTrout", "RecipeCookedCarp", "RecipeCookedMackerel"]:
		var r: Dictionary = GameData.RECIPES[id].get("recipe")
		assert_eq([r["station"], r["domain"]], ["hearth", "cooking"], "%s cooks at a hearth" % id)
	var craft := CraftingSlice.new()
	var inv := InventorySlice.new()
	var station := StationSlice.new()
	add_child(inv)
	add_child(station)
	add_child(craft)
	craft.inventory_slice = inv
	craft.station_slice = station
	craft.position_of = func(_pid: String) -> Variant: return Vector3.ZERO
	inv.add_item("RiverTrout", 2)
	assert_eq(str(craft.craft("RecipeCookedTrout", "p1")["reason"]), "station_required:hearth", "no hearth, no cooking")
	assert_eq([inv.get_item_count("RiverTrout"), inv.get_item_count("CookedFish")], [2, 0], "and the fish is kept")
	station.place_station("hearth", Vector3(1, 0, 0))
	var done: Dictionary = craft.craft("RecipeCookedTrout", "p1")
	assert_true(bool(done["success"]), "a hearth in reach cooks it: %s" % str(done["reason"]))
	assert_eq([inv.get_item_count("RiverTrout"), inv.get_item_count("CookedFish")], [1, 1], "one raw fish gives one cooked")
	for n: Node in [craft, station, inv]:
		n.free()
