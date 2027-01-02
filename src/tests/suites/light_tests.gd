extends "res://src/tests/test_support.gd"
## Phase 350 — light in the dark: placing and feeding lights on the host, burn-out read from the world clock, saves,
## the torch in the hand, the light pool's budget and daylight, cooking at a fire, and night hunters staying off it.

const StationWiring := preload("res://src/world/station_wiring.gd")
const LightWiring := preload("res://src/world/light_wiring.gd")
const LightRules := preload("res://src/world/light_rules.gd")
const LightPool := preload("res://src/world/light_pool.gd")
const HeldItemWiring := preload("res://src/character/held_item_wiring.gd")
const InteractTarget := preload("res://src/player/interact_target.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const I18n := preload("res://src/core/i18n.gd")

const AT := Vector3(0.5, 10.0, 0.5)

func register() -> void:
	_run_test("light: a torch or campfire is placed in reach; far, on another's structure or too fast is refused", _test_place)
	_run_test("light: a campfire burns the fabric time per fuel item, goes out, and more fuel extends it", _test_fuel)
	_run_test("light: feeding a fire is refused out of reach, to strangers, with nothing to burn and over the cap", _test_fuel_refusals)
	_run_test("light: a save and load keeps a lit fire's remaining time and drops nonsense", _test_save)
	_run_test("light: a lantern never goes out; a torch is used up, a fire comes back to the pack", _test_pick_up)
	_run_test("light: the torch in the hand burns down, is taken when spent, and a placed one keeps what it burnt", _test_held)
	_run_test("light: the pool lights the nearest sources, follows the camera and is dark by day", _test_pool)
	_run_test("light: a server or headless boot builds no lights", _test_headless)
	_run_test("light: a lit campfire cooks like a hearth and keeps night hunters' attention off", _test_stands_in)
	_run_test("light: E feeds a campfire, and every key is in both locales", _test_interact_and_keys)

## A host rig with a clock the test moves. `p1` stands at AT holding nothing.
func _rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	reg.ensure_player("p2")
	var st := StationSlice.new()
	add_child(st)
	var held := HeldItemWiring.new()
	held.root = root
	root._registry = reg
	root._station = st
	root._held_item_wiring = held
	root._is_client = false
	var w := StationWiring.new()
	w.root = root
	root._station_wiring = w
	var pos := {}
	w.position_of = func(pid: String) -> Variant: return pos.get(pid, AT)
	var lw := LightWiring.new()
	root._light_wiring = lw
	var t := { "days": 10.0, "sec": 100.0 }
	lw.days = func() -> float: return t["days"]
	lw.mono_sec = func() -> float: return t["sec"]
	lw.position_of = w.position_of
	lw.root = root
	lw._connect_all()
	return { "root": root, "reg": reg, "st": st, "w": w, "lw": lw, "held": held, "pos": pos, "t": t }

func _free_rig(r: Dictionary) -> void:
	r["lw"].unwire()
	r["w"].unwire()
	r["st"].free()
	r["reg"].free()
	r["root"].free()

func _inv(r: Dictionary, pid: String) -> Node:
	return r["reg"].get_inventory(pid)

func _place(r: Dictionary, pid: String, item: String, off := Vector3(2, 0, 0)) -> String:
	r["w"]._last_place.clear()
	return r["w"].resolve("place", { "item": item, "ox": off.x, "oy": off.y, "oz": off.z, "rot": 0 }, pid)

func _only_station(r: Dictionary) -> Dictionary:
	return (r["st"].get_all_stations() as Array).back()

func _feed(r: Dictionary, pid: String, id: String) -> String:
	r["t"]["sec"] += 1.0
	return r["w"].resolve("fuel", { "id": id }, pid)

func _test_place() -> void:
	var r := _rig()
	_inv(r, "p1").add_item("Torch", 5)
	_inv(r, "p1").add_item("Campfire", 2)
	assert_eq(_place(r, "p1", "Torch"), "", "a torch in reach")
	assert_near_eq(float(_only_station(r)["until"]), 10.0 + 6.0 / 24.0, "a placed torch burns its six hours")
	assert_eq(_place(r, "p1", "Campfire", Vector3(-2, 0, 0)), "", "a campfire in reach")
	assert_eq(float(_only_station(r)["until"]), LightRules.UNLIT, "placed unlit")
	assert_eq(_place(r, "p1", "Torch", Vector3(40, 0, 0)), "far", "out of reach")
	r["st"].structure_guard = func(pid: String, _p: Vector3) -> String: return "not_owner" if pid == "p1" else ""
	assert_eq(_place(r, "p1", "Torch", Vector3(0, 0, 2)), "blocked", "another's structure")
	r["st"].structure_guard = Callable()
	assert_eq(_place(r, "p1", "Torch", Vector3(0, 0, 2)), "", "and allowed on ground of one's own")
	assert_eq(r["w"].resolve("place", { "item": "Torch", "ox": 0, "oy": 0, "oz": -2, "rot": 0 }, "p1"), "rate", "too fast")
	_free_rig(r)

func assert_near_eq(a: float, b: float, msg: String) -> void:
	assert_true(absf(a - b) < 1.0e-5, "%s (%f vs %f)" % [msg, a, b])

func _test_fuel() -> void:
	var r := _rig()
	_inv(r, "p1").add_item("Campfire", 1)
	_inv(r, "p1").add_item("Branch", 3)
	_place(r, "p1", "Campfire")
	var id: String = _only_station(r)["id"]
	assert_eq(_feed(r, "p1", id), "", "a branch lights it")
	var until := float(_only_station(r)["until"])
	assert_near_eq(until, 10.0 + 1.0 / 24.0, "one hour a branch")
	assert_true(LightRules.is_lit(until, 10.02) and not LightRules.is_lit(until, 10.05), "and it goes out")
	assert_eq(_feed(r, "p1", id), "", "another")
	assert_near_eq(float(_only_station(r)["until"]), 10.0 + 2.0 / 24.0, "extends it")
	r["t"]["days"] = 20.0
	assert_eq(_feed(r, "p1", id), "", "a dead fire is relit")
	assert_near_eq(float(_only_station(r)["until"]), 20.0 + 1.0 / 24.0, "from now, not from when it died")
	assert_eq(_inv(r, "p1").get_item_count("Branch"), 0, "each cost one branch")
	_free_rig(r)

func _test_fuel_refusals() -> void:
	var r := _rig()
	_inv(r, "p1").add_item("Campfire", 1)
	_place(r, "p1", "Campfire")
	var id: String = _only_station(r)["id"]
	assert_eq(_feed(r, "p1", id), "no_fuel", "empty pack")
	_inv(r, "p1").add_item("Branch", 100)
	_inv(r, "p2").add_item("Branch", 1)
	assert_eq(_feed(r, "p2", id), "not_owner", "a stranger")
	r["pos"]["p1"] = AT + Vector3(30, 0, 0)
	assert_eq(_feed(r, "p1", id), "far", "out of reach")
	r["pos"].erase("p1")
	assert_eq(_feed(r, "p1", "station_999"), "no_station", "no such fire")
	assert_eq(_feed(r, "p1", id), "", "in reach")
	assert_eq(r["w"].resolve("fuel", { "id": id }, "p1"), "rate", "too fast")
	for i in 47:
		_feed(r, "p1", id)
	assert_eq(_feed(r, "p1", id), "fuel_full", "no more than the fabric's most")
	assert_eq(_inv(r, "p1").get_item_count("Branch"), 52, "a refused feed costs nothing")
	_free_rig(r)

func _test_save() -> void:
	var r := _rig()
	_inv(r, "p1").add_item("Campfire", 1)
	_inv(r, "p1").add_item("Thornwood", 1)
	_place(r, "p1", "Campfire")
	_feed(r, "p1", _only_station(r)["id"])
	var until := float(_only_station(r)["until"])
	assert_near_eq(until, 10.0 + 4.0 / 24.0, "a log is four hours")
	var data: Array = r["st"].get_station_data()
	var other := StationSlice.new()
	add_child(other)
	other.apply_station_data(JSON.parse_string(JSON.stringify(data)))
	assert_near_eq(float(other.get_all_stations()[0]["until"]), until, "the remaining time survives")
	data[0]["until"] = "soon"
	other.apply_station_data(data)
	assert_eq(float(other.get_all_stations()[0]["until"]), LightRules.UNLIT, "nonsense reads as unlit")
	data[0].erase("until")
	other.apply_station_data(data)
	assert_eq(float(other.get_all_stations()[0]["until"]), LightRules.UNLIT, "an old save loads")
	other.free()
	r["lw"]._used = { "p1": 0.1 }
	var saved: Dictionary = r["lw"].to_data()
	r["lw"].load_record({ "lights": saved })
	assert_near_eq(float(r["lw"]._used["p1"]), 0.1, "a part-burnt torch is kept")
	r["lw"].load_record({ "lights": { "p1": -4, "p2": "x", 3: 1.0 } })
	assert_true(r["lw"]._used.is_empty(), "nonsense is dropped")
	r["lw"].load_record({})
	_free_rig(r)

func _test_pick_up() -> void:
	var r := _rig()
	for item in ["Torch", "Lantern", "Campfire"]:
		_inv(r, "p1").add_item(item, 1)
	_place(r, "p1", "Lantern")
	assert_eq(float(_only_station(r)["until"]), LightRules.NEVER, "a lantern does not burn out")
	assert_true(LightRules.is_lit(LightRules.NEVER, 1.0e6), "ever")
	var lantern: String = _only_station(r)["id"]
	_place(r, "p1", "Torch", Vector3(-2, 0, 0))
	var torch: String = _only_station(r)["id"]
	_place(r, "p1", "Campfire", Vector3(0, 0, 2))
	var fire: String = _only_station(r)["id"]
	for id in [lantern, torch, fire]:
		r["w"]._last_pick.clear()
		assert_eq(r["w"].resolve("pick_up", { "id": id }, "p1"), "", "picked up %s" % id)
	assert_eq(_inv(r, "p1").get_item_count("Lantern"), 1, "the lantern is back")
	assert_eq(_inv(r, "p1").get_item_count("Campfire"), 1, "so is the fire's ring")
	assert_eq(_inv(r, "p1").get_item_count("Torch"), 0, "a lit torch is used up")
	_free_rig(r)

func _test_held() -> void:
	var r := _rig()
	_inv(r, "p1").add_item("Torch", 2)
	r["held"]._held["p1"] = "Torch"
	r["lw"].burn_held(["p1"])
	r["t"]["days"] += 4.0 / 24.0
	r["lw"].burn_held(["p1"])
	assert_near_eq(float(r["lw"]._used["p1"]), 4.0 / 24.0, "four hours burnt")
	r["held"]._held["p1"] = ""
	r["lw"].burn_held(["p1"])
	r["t"]["days"] += 1.0
	r["held"]._held["p1"] = "Torch"
	r["lw"].burn_held(["p1"])
	assert_eq(_inv(r, "p1").get_item_count("Torch"), 2, "nothing burns put away")
	_place(r, "p1", "Torch")
	assert_near_eq(float(_only_station(r)["until"]), r["t"]["days"] + 2.0 / 24.0, "the placed one has two hours left")
	r["lw"].burn_held(["p1"])
	r["t"]["days"] += 7.0 / 24.0
	r["lw"].burn_held(["p1"])
	assert_eq(_inv(r, "p1").get_item_count("Torch"), 0, "a spent torch is taken")
	_free_rig(r)

func _source(key: String, at: Vector3) -> Dictionary:
	return { "key": key, "position": at, "radius": 8.0, "color": Color.ORANGE, "energy": 2.0, "flicker": 0.0, "fire": true }

func _lit(pool: Node) -> Array:
	return pool.get_children().filter(func(n: Node) -> bool: return n is OmniLight3D and (n as OmniLight3D).visible)

func _test_pool() -> void:
	var pool := LightPool.new()
	add_child(pool)
	var list: Array = []
	for i in LightPool.budget() + 4:
		list.append(_source("s%d" % i, Vector3(i * 10.0, 0, 0)))
	var day := { "v": 0.0 }
	pool.sources = func() -> Array: return list
	pool.daylight = func() -> float: return day["v"]
	pool.refresh(Vector3.ZERO)
	var lit := _lit(pool)
	assert_eq(lit.size(), LightPool.budget(), "no more than the budget")
	assert_true(lit.all(func(l: OmniLight3D) -> bool: return l.position.x < LightPool.budget() * 10.0), "the nearest ones")
	assert_eq(pool.get_children().filter(func(n: Node) -> bool: return n is MeshInstance3D).size(), list.size(), "all show a flame")
	pool.refresh(Vector3(list.size() * 10.0, 0, 0))
	assert_true(_lit(pool).all(func(l: OmniLight3D) -> bool: return l.position.x >= 40.0), "a moved camera moves the lights")
	day["v"] = 1.0
	pool.refresh(Vector3.ZERO)
	assert_true(pool.get_children().all(func(n: Node) -> bool: return not (n is OmniLight3D) or (n as OmniLight3D).light_energy == 0.0), "no light by day")
	list.clear()
	pool.refresh(Vector3.ZERO)
	assert_eq(_lit(pool).size(), 0, "nothing to light")
	pool.free()

func _test_headless() -> void:
	var r := _rig()
	r["root"]._is_server = true
	r["lw"].attach()
	assert_true(r["lw"].pool == null, "no pool on a server")
	assert_eq(r["st"].find_children("*", "OmniLight3D", true, false).size(), 0, "no lights")
	r["root"]._is_server = false
	if DisplayServer.get_name() == "headless":
		r["lw"].attach()
		assert_true(r["lw"].pool == null, "none on a headless boot either")
	_free_rig(r)

func _test_stands_in() -> void:
	var r := _rig()
	r["st"].stands_in = r["lw"].stands_in
	_inv(r, "p1").add_item("Campfire", 1)
	_inv(r, "p1").add_item("Branch", 1)
	_place(r, "p1", "Campfire")
	var at: Vector3 = _only_station(r)["position"]
	assert_eq(r["st"].nearest_station(at, "hearth", 4.0), "", "a cold ring is no hearth")
	assert_eq(r["lw"].repelling_fires().size(), 0, "and frightens nothing")
	_feed(r, "p1", _only_station(r)["id"])
	assert_eq(r["st"].nearest_station(at, "hearth", 4.0), str(_only_station(r)["id"]), "a lit one cooks")
	assert_eq(r["st"].nearest_station(at, "forge", 4.0), "", "nothing else")
	var fires: Array = r["lw"].repelling_fires()
	assert_eq(fires.size(), 1, "one fire to stay out of")
	assert_eq(float(fires[0]["radius"]), float(LightRules.of("campfire")["radius"]), "its light's radius")
	_free_rig(r)

func _test_interact_and_keys() -> void:
	var stations := [{ "id": "station_1", "type": "campfire", "position": Vector3(1, 0, 0) },
		{ "id": "station_2", "type": "torch", "position": Vector3(-1, 0, 0) }]
	var cands: Array = InteractTarget.gather(Vector3.ZERO, stations, [])
	assert_eq(cands.size(), 1, "only the fire is acted on")
	assert_eq(str(cands[0]["kind"]), "fire", "E feeds it")
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for key in ["interact.fuel", "placing.ok.fuel", "placing.refused.no_fuel", "placing.refused.fuel_full", "light.torch_spent"]:
		for loc in cats:
			assert_true(str((cats[loc] as Dictionary).get(key, "")) != "", "%s has %s" % [loc, key])
