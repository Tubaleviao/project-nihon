extends "res://src/tests/test_support.gd"
## Phase 404 — the chest in the tutorial: its three steps right after the forge, the deposit that completes the last one
## (the host's word, never the request), and what an existing player's chest already passes.

const Rules := preload("res://src/tutorial/tutorial_rules.gd")
const State := preload("res://src/tutorial/tutorial_state.gd")
const TutorialSlice := preload("res://src/tutorial/tutorial_slice.gd")
const TutorialWiring := preload("res://src/tutorial/tutorial_wiring.gd")
const ChestSlice := preload("res://src/world/chest_slice.gd")
const ChestWiring := preload("res://src/world/chest_wiring.gd")
const GameRootScript := preload("res://src/core/game_root.gd")
const FIXTURE := "user://test_tutorial_chest.json"
const CHEST_STEPS := ["craft_chest", "place_chest", "store_item"]
const HOST := "host"
const PEER := "p2"
const PEER_ID := 7

func register() -> void:
	_run_test("tutorial chest: the steps come up right after the forge, and craft_tool does not wait for them", _test_order)
	_run_test("tutorial chest: the host's own accepted deposit completes the step; a refused one and another player's do not", _test_host_deposit)
	_run_test("tutorial chest: a client hears of its own accepted deposit alone, and a host ignores the notice", _test_client_deposit)
	_run_test("tutorial chest: a chest near the player passes making and placing it; one in the pack passes only making it", _test_existing_chest)
	_run_test("tutorial chest: a tutorial saved before the chest steps keeps its progress", _test_old_save)

func _before(id: String) -> Array:
	var out: Array = []
	for s in Rules.steps():
		if str(s["id"]) == id:
			break
		out.append(str(s["id"]))
	return out

func _slice(done: Array) -> TutorialSlice:
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	sl.mark_done_silently(done)
	return sl

func _drop(sl: TutorialSlice) -> void:
	sl.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

func _current(sl: TutorialSlice) -> String:
	return str(sl.current_step().get("id", ""))

func _test_order() -> void:
	var sl := _slice(_before("place_forge"))
	var events := {
		"place_forge": ["station_placed", { "type": "forge" }],
		"craft_chest": ["item_crafted", { "item": "Chest", "tags": [] }],
		"place_chest": ["station_placed", { "type": "chest" }],
		"store_item": ["chest_stored", {}],
	}
	for id: String in ["place_forge", "craft_chest", "place_chest", "store_item"]:
		assert_eq(_current(sl), id, "%s is on the card" % id)
		assert_eq(sl.note_event(str(events[id][0]), events[id][1]), id, "and its event completes it")
	assert_eq(_current(sl), "craft_tool", "the pick follows the chest")
	_drop(sl)
	var skips := _slice(_before("craft_chest"))
	assert_eq(_current(skips), "craft_chest", "the chest is on the card")
	assert_eq(skips.note_event("item_crafted", { "item": "FerritePick", "tags": ["pick"] }), "craft_tool", "the pick can be made with the chest steps open")
	for id: String in CHEST_STEPS:
		assert_false(skips.is_done(id), "%s is still open" % id)
	_drop(skips)

class Net extends NetworkingSlice:
	var sent: Array = []
	func send_own_state(peer_id: int, data: Dictionary) -> void:
		sent.append([peer_id, data])

## A root whose host has a chest of its own ("c1") and one of the peer's ("c2"), both opened by their owners, and the
## chest wiring's result handler on the real intent path.
func _rig() -> Dictionary:
	var root := GameRootScript.new()   # never in the tree: only its fields are read
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player(HOST)
	reg.ensure_player(HOST)
	reg.ensure_player(PEER)
	reg._peer_ids[PEER_ID] = PEER
	var chests := ChestSlice.new()
	chests.registry = reg
	chests.position_of = func(_pid: String) -> Variant: return Vector3.ZERO
	add_child(chests)
	var net := Net.new()
	add_child(net)
	root._registry = reg
	root._chests = chests
	root._networking = net
	var w := ChestWiring.new()
	w.root = root
	GameBus.chest_resolved.connect(w._on_resolved)
	for row: Array in [["c1", HOST], ["c2", PEER]]:
		reg.get_inventory(row[1]).add_item("Ferrite", 5)
		assert_true(chests.register(row[0], "chest", Vector3.ZERO, row[1]), "%s's chest stands" % row[1])
		assert_eq(chests.open(row[1], row[0]), "", "and is open")
	return { "root": root, "reg": reg, "chests": chests, "net": net, "w": w }

func _free_rig(r: Dictionary) -> void:
	GameBus.chest_resolved.disconnect(r["w"]._on_resolved)
	for k: String in ["net", "chests", "reg", "root"]:
		r[k].free()

func _test_host_deposit() -> void:
	var r := _rig()
	var sl := _slice(_before("store_item"))
	var hear := func(kind: String, params: Dictionary) -> void: sl.note_event(kind, params)
	GameBus.tutorial_event.connect(hear)
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 50 }, "")
	assert_eq(r["chests"].items_of("c1"), {}, "more than the pack holds is refused")
	assert_false(sl.is_done("store_item"), "and a refused deposit completes nothing")
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 2 }, PEER)
	assert_eq(r["chests"].items_of("c2"), { "Ferrite": 2 }, "the other player's deposit is accepted")
	assert_false(sl.is_done("store_item"), "but it is not this player's")
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 2 }, "")
	assert_eq(r["chests"].items_of("c1"), { "Ferrite": 2 }, "the player's own is accepted")
	assert_true(sl.is_done("store_item"), "and completes the step")
	GameBus.tutorial_event.disconnect(hear)
	_drop(sl)
	_free_rig(r)

func _test_client_deposit() -> void:
	var r := _rig()
	var net: Net = r["net"]
	var told := func() -> Array:
		return net.sent.filter(func(e: Array) -> bool: return (e[1] as Dictionary).has("chest_stored"))
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 50 }, PEER)
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 1 }, "")
	assert_eq(told.call(), [], "a refused deposit and the host's own tell the peer nothing")
	GameBus.chest_intent.emit("put", { "item": "Ferrite", "qty": 1 }, PEER)
	assert_eq(told.call(), [[PEER_ID, { "chest_stored": true }]], "the peer's accepted deposit is told to that peer alone")
	GameBus.chest_intent.emit("take", { "item": "Ferrite", "qty": 1 }, PEER)
	assert_eq((told.call() as Array).size(), 1, "taking it back is no deposit")
	# The client's side of that notice.
	var heard: Array = []
	var hear := func(kind: String, _params: Dictionary) -> void: heard.append(kind)
	GameBus.tutorial_event.connect(hear)
	var w: ChestWiring = r["w"]
	w.apply_own_view({ "chest_stored": true })
	assert_eq(heard, [], "a host does not take the notice from anyone")
	r["root"]._is_client = true
	w.apply_own_view({ "chest_stored": true })
	assert_eq(heard, ["chest_stored"], "a client's tutorial hears it")
	for junk: Variant in [false, 1, "yes", null, {}]:
		w.apply_own_view({ "chest_stored": junk })
	assert_eq(heard.size(), 1, "and nothing but true counts")
	GameBus.tutorial_event.disconnect(hear)
	_free_rig(r)

func _test_existing_chest() -> void:
	var placed := TutorialWiring.facts_of({}, {}, [{ "type": "chest", "position": Vector3(5, 0, 0) }], Vector3.ZERO, false)
	assert_eq(placed["placed"], ["Chest"], "a chest that stands was crafted")
	var sl := _slice(_before("craft_chest"))
	assert_eq(sl.complete_met(placed), ["craft_chest", "place_chest"], "a chest near the player passes making and placing it")
	assert_eq(_current(sl), "store_item", "and only storing is left")
	assert_eq(sl.complete_met(placed), [], "which no fact shows")
	_drop(sl)
	var pack := TutorialWiring.facts_of({}, { "Chest": 1 }, [], Vector3.ZERO, false)
	var carries := _slice(_before("craft_chest"))
	assert_eq(carries.complete_met(pack), ["craft_chest"], "a chest in the pack passes making it")
	assert_eq(_current(carries), "place_chest", "and is still to be placed")
	_drop(carries)
	var far := TutorialWiring.facts_of({}, {}, [{ "type": "chest", "position": Vector3(900, 0, 0) }], Vector3.ZERO, false)
	assert_eq(far["placed"], [], "a chest far away is not the player's")
	assert_true(Rules.ids_satisfied(placed).has("place_chest") and not Rules.ids_satisfied(placed).has("store_item"),
		"a veteran's tutorial starts past the chest that stands, not past the storing")

func _test_old_save() -> void:
	var old := { "enabled": true, "done": _before("craft_chest") + ["craft_tool", "use_tool"], "dismissed": ["trade"] }
	State.save_state(old, FIXTURE)
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	sl.load_saved()
	assert_eq(sl.state["done"], old["done"], "every step done stays done")
	assert_eq(sl.state["dismissed"], ["trade"], "and every dismissed one dismissed")
	assert_eq(_current(sl), "craft_chest", "the chest is the first thing left")
	_drop(sl)
