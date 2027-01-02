extends "res://src/tests/test_support.gd"
## Phase 352 — husbandry on the host: stay and follow, feeding, breeding and its caps, produce, saves, what each
## machine is told, and the animal menu.

const HusbandryWiring := preload("res://src/creature/husbandry_wiring.gd")
const HusbandryRules := preload("res://src/creature/husbandry_rules.gd")
const StationWiring := preload("res://src/world/station_wiring.gd")
const AnimalMenu := preload("res://src/ui/animal_menu.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const I18n := preload("res://src/core/i18n.gd")

const AT := Vector3(0.5, 10.0, 0.5)

class _Clans extends Node:
	func same_clan(a: String, b: String) -> bool:
		return [a, b].has("p1") and [a, b].has("mate")

class _Owner extends Node:
	var at := Vector3.ZERO
	func companion_target(_player_id: String) -> Variant:
		return at

func register() -> void:
	_run_test("husbandry: stay holds an animal near its spot, survives a save, and follow restores the old way", _test_stay)
	_run_test("husbandry: only the owner commands an animal, from within reach", _test_ownership)
	_run_test("husbandry: two fed adults have one young, which grows up on the world clock", _test_breed)
	_run_test("husbandry: cooldown, missing food and the cap refuse a feed and take nothing", _test_breed_refusals)
	_run_test("husbandry: produce once per interval to the owner or clan, refused early and to strangers", _test_produce)
	_run_test("husbandry: a save drops nonsense and a released animal is forgotten", _test_save_and_release)
	_run_test("husbandry: the view names no owner, the menu follows it, and every key is in both locales", _test_view_menu_keys)

## A host rig with a clock the test moves; every player stands at AT.
func _rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	reg.set_local_player("host")
	for p in ["p1", "p2", "mate"]:
		reg.ensure_player(p)
	var c := CreatureSlice.new()
	add_child(c)
	var ai := CreatureAI.new()
	ai.creature_slice = c
	add_child(ai)
	var owner := _Owner.new()
	ai.taming_slice = owner
	var clans := _Clans.new()
	root._registry = reg
	root._creature = c
	root._creature_ai = ai
	root._clans = clans
	root._is_client = false
	var sw := StationWiring.new()
	sw.root = root
	root._station_wiring = sw
	var w := HusbandryWiring.new()
	w.root = root
	var t := { "days": 10.0, "sec": 100.0 }
	var pos := {}
	w.days = func() -> float: return t["days"]
	w.mono_sec = func() -> float: return t["sec"]
	w.position_of = func(pid: String) -> Variant: return pos.get(pid, AT)
	w._connect_all()
	return { "root": root, "reg": reg, "c": c, "ai": ai, "owner": owner, "clans": clans, "w": w, "t": t, "pos": pos }

func _free_rig(r: Dictionary) -> void:
	r["w"].unwire()
	HusbandryRules.ready = []
	for k in ["ai", "c", "reg", "owner", "clans", "root"]:
		r[k].free()

## A tame animal of `species`, `off` metres from AT.
func _animal(r: Dictionary, id: String, species: String, owner: String, off := Vector3(1, 0, 0)) -> String:
	var w: Object = r["w"]
	w.records[id] = w._record(species, owner, WorldPos.from_world(AT.x + off.x, AT.y + off.y, AT.z + off.z))
	w._place(id, w.records[id])
	return id

func assert_near_eq(a: float, b: float, msg: String) -> void:
	assert_true(absf(a - b) < 1.0e-5, "%s (%f vs %f)" % [msg, a, b])

func _act(r: Dictionary, pid: String, action: String, id: String) -> String:
	r["t"]["sec"] += 1.0
	return r["w"].act(pid, action, id)

func _inv(r: Dictionary, pid: String) -> Node:
	return r["reg"].get_inventory(pid)

func _tick_animal(r: Dictionary, id: String, ticks: int) -> float:
	var inst: Dictionary = r["c"].instance_record(id)
	for i in ticks:
		r["ai"]._tick_companion(id, inst, 0.1)
	return (inst["position"] as Vector3).distance_to(AT)

func _test_stay() -> void:
	var r := _rig()
	r["c"].apply_creature_pos("b1", "ForestBoar", "idle", WorldPos.from_world(AT.x + 1.0, AT.y, AT.z), 10.0)
	r["c"].mark_tamed("b1", "p1")
	r["ai"].on_companion_tamed("b1", "p1")
	assert_eq(_act(r, "p1", "stay", "b1"), "", "the owner tells it to stay (and it was adopted as theirs)")
	r["owner"].at = AT + Vector3(60, 0, 0)
	assert_true(_tick_animal(r, "b1", 200) <= HusbandryRules.num("stayRadius") + 1.0, "it stays while its owner walks off")
	var saved: Variant = JSON.parse_string(JSON.stringify(r["w"].to_data()))
	var other := _rig()
	other["w"].load_record(saved)
	other["w"].maintain()
	assert_eq(str(other["c"].get_tamed_by("b1")), "p1", "the load stands it in the world, still theirs")
	other["ai"].on_companion_tamed("b1", "p1")
	other["owner"].at = AT + Vector3(60, 0, 0)
	assert_true(_tick_animal(other, "b1", 200) <= HusbandryRules.num("stayRadius") + 1.0, "and still staying")
	assert_eq(_act(other, "p1", "follow", "b1"), "far" if _tick_animal(other, "b1", 0) > HusbandryRules.num("reach") else "", "follow")
	assert_true(_tick_animal(other, "b1", 200) > 20.0, "told to follow it walks after its owner again")
	_free_rig(other)
	_free_rig(r)

func _test_ownership() -> void:
	var r := _rig()
	var id := _animal(r, "b1", "ForestBoar", "p1")
	assert_eq(_act(r, "p2", "stay", id), "not_yours", "a stranger")
	assert_eq(_act(r, "mate", "stay", id), "not_yours", "a clan mate commands nothing")
	assert_eq(_act(r, "p1", "stay", "nobody"), "not_yours", "an unknown animal")
	assert_eq(_act(r, "p1", "dance", id), "bad_args", "an unknown action")
	r["pos"]["p1"] = AT + Vector3(40, 0, 0)
	assert_eq(_act(r, "p1", "stay", id), "far", "out of reach")
	r["pos"].erase("p1")
	assert_eq(_act(r, "p1", "stay", id), "", "the owner in reach")
	assert_eq(r["w"].act("p1", "follow", id), "rate", "too fast")
	assert_false(bool(r["c"].instance_record(id).get("stay", null) == null), "the spot is on the instance")
	_free_rig(r)

func _test_breed() -> void:
	var r := _rig()
	var a := _animal(r, "b1", "ForestBoar", "p1")
	var b := _animal(r, "b2", "ForestBoar", "p1", Vector3(2, 0, 0))
	_inv(r, "p1").add_item("Marrowroot", 2)
	assert_eq(_act(r, "p1", "feed", a), "", "the first eats")
	assert_eq(r["w"].records.size(), 2, "one fed animal breeds nothing")
	assert_eq(_act(r, "p1", "feed", b), "", "the second eats")
	assert_eq(r["w"].records.size(), 3, "one young")
	assert_eq(_inv(r, "p1").get_item_count("Marrowroot"), 0, "a food each")
	var young := "creature_young_0"
	assert_eq(str(r["w"].records[young]["owner"]), "p1", "owned by the feeder")
	assert_eq(str(r["c"].get_tamed_by(young)), "p1", "bound in the world")
	assert_near_eq(float(r["c"].instance_record(young)["scale"]), HusbandryRules.num("youngScale"), "drawn small")
	assert_eq(_act(r, "p1", "feed", young), "young", "a young one is not fed")
	r["t"]["days"] += 35.0 / 24.0
	r["w"].maintain()
	assert_true(bool(r["w"].view_for("p1")[young]["young"]), "young before the growth time")
	r["t"]["days"] += 2.0 / 24.0
	r["w"].maintain()
	assert_false(bool(r["w"].view_for("p1")[young]["young"]), "grown after it")
	assert_near_eq(float(r["c"].instance_record(young)["scale"]), 1.0, "drawn full size")
	_free_rig(r)

func _test_breed_refusals() -> void:
	var r := _rig()
	var a := _animal(r, "b1", "ForestBoar", "p1")
	var b := _animal(r, "b2", "ForestBoar", "p1", Vector3(2, 0, 0))
	assert_eq(_act(r, "p1", "feed", a), "no_food", "nothing to feed it")
	_inv(r, "p1").add_item("Marrowroot", 8)
	assert_eq(_act(r, "p1", "feed", a), "", "fed")
	assert_eq(_act(r, "p1", "feed", a), "fed", "already fed")
	var filler: int = int(HusbandryRules.num("perOwner")) - 2
	for i in filler:
		r["w"].records["f%d" % i] = r["w"]._record("SteppeBison", "p1", WorldPos.from_world(500.0, 0.0, 500.0))
	var had: int = _inv(r, "p1").get_item_count("Marrowroot")
	assert_eq(_act(r, "p1", "feed", b), "cap", "no room for a young one")
	assert_eq(_inv(r, "p1").get_item_count("Marrowroot"), had, "and nothing was eaten")
	for i in filler:
		r["w"].records.erase("f%d" % i)
	assert_eq(_act(r, "p1", "feed", b), "", "with room it breeds")
	assert_eq(_act(r, "p1", "feed", a), "cooldown", "a parent rests")
	r["t"]["days"] += 49.0 / 24.0
	assert_eq(_act(r, "p1", "feed", a), "", "after the cooldown it eats again")
	_free_rig(r)

func _test_produce() -> void:
	var r := _rig()
	var a := _animal(r, "b1", "SteppeBison", "p1")
	assert_eq(_act(r, "p1", "collect", a), "hungry", "unfed gives nothing")
	_inv(r, "p1").add_item("Sunwheat", 2)
	assert_eq(_act(r, "p1", "feed", a), "", "fed")
	assert_eq(_act(r, "p1", "collect", a), "early", "before the interval")
	r["t"]["days"] += 25.0 / 24.0
	assert_eq(_act(r, "p2", "collect", a), "not_yours", "a stranger")
	assert_eq(_act(r, "p1", "collect", a), "", "the owner collects")
	assert_eq(_inv(r, "p1").get_item_count("BisonWool"), 1, "into the pack")
	assert_eq(_act(r, "p1", "collect", a), "hungry", "once per meal")
	assert_eq(_act(r, "p1", "feed", a), "", "fed again")
	assert_eq(_act(r, "p1", "collect", a), "early", "once per interval")
	r["t"]["days"] += 25.0 / 24.0
	assert_eq(_act(r, "mate", "collect", a), "", "a clan mate collects")
	assert_eq(_inv(r, "mate").get_item_count("BisonWool"), 1, "into their own pack")
	_free_rig(r)

func _test_save_and_release() -> void:
	var r := _rig()
	var a := _animal(r, "b1", "RidgeHawk", "p1")
	var data: Dictionary = r["w"].to_data()
	data["animals"]["bad1"] = { "species": "Nope", "owner": "p1", "pos": data["animals"][a]["pos"] }
	data["animals"]["bad2"] = { "species": "ForestBoar", "owner": "", "pos": data["animals"][a]["pos"] }
	data["animals"]["bad3"] = "junk"
	r["w"].load_record(data)
	assert_eq(r["w"].records.keys(), [a], "only the sound entry loads")
	r["w"].load_record(null)
	assert_eq(r["w"].records.size(), 0, "an old save has none")
	r["w"].load_record(data)
	r["w"].maintain()
	r["c"].release_tamed_by("p1")
	r["w"].maintain()
	assert_eq(r["w"].records.size(), 0, "a released animal is forgotten")
	_free_rig(r)

func _test_view_menu_keys() -> void:
	var r := _rig()
	var a := _animal(r, "b1", "SteppeBison", "p1")
	var mine: Dictionary = r["w"].view_for("p1")[a]
	assert_false(JSON.stringify(r["w"].view_for("p2")).contains("p1"), "no owner id is told")
	assert_eq(AnimalMenu.entries(mine), [["stay", true], ["feed", true], ["collect", false]], "the owner's menu")
	assert_eq(AnimalMenu.entries(r["w"].view_for("p2")[a]), [["stay", false], ["feed", false], ["collect", false]], "a stranger's")
	r["w"].view = { a: { "ready": true, "clan": true } }
	r["w"]._apply_view()
	assert_eq(HusbandryRules.ready_targets(AT).size(), 1, "E offers to collect from a ready one in reach")
	assert_eq(HusbandryRules.ready_targets(AT + Vector3(40, 0, 0)).size(), 0, "and not from afar")
	var keys: Array = ["interact.collect"]
	for entry in ["stay", "follow", "feed", "collect"]:
		keys.append_array(["husbandry.menu." + entry, "husbandry.ok." + entry])
	for why in ["bad_args", "not_yours", "far", "no_food", "no_food_taken", "fed", "cooldown", "cap", "young", "hungry", "early", "full"]:
		keys.append("husbandry.refused." + why)
	for item in ["Truffle", "BisonWool", "HawkEgg"]:
		keys.append("item.%s.name" % item)
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var content: Dictionary = I18n.parse_csv("res://locale/content.csv")["catalog"]
	for loc in ["en", "pt_BR"]:
		for key: String in keys:
			var from: Dictionary = content if key.begins_with("item.") else cats
			assert_true(str((from.get(loc, {}) as Dictionary).get(key, "")) != "", "%s has %s" % [loc, key])
	_free_rig(r)
