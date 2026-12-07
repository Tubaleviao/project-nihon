extends "res://src/tests/test_support.gd"
## Phase 234 — boats on the wire and in the wiring: an intent from an un-handshaked peer is dropped, the host binds
## the sender and keeps only short scalar args, a client never sends a vehicle position (the packet is dropped), a
## client applies the host's vehicle entries, a rider aboard is capped at the boat's speed, a saved boat comes back
## and the depth under a point reads a real lake.

const GameRoot := preload("res://src/core/game_root.gd")
const VehicleWiring := preload("res://src/world/vehicle_wiring.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const VehicleSlice := preload("res://src/world/vehicle_slice.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const SEED := 42
const LAKE_WINDOW := Vector2i(0, -256)

func register() -> void:
	_run_test("vehicle wiring: the host caps an aboard rider at the boat's water speed, and frees the cap on foot", _test_speed_cap)
	_run_test("vehicle wiring: the save job carries vehicles and the load restores them", _test_save_load)
	_run_test("vehicle wiring: the water depth reads a real lake and is zero on dry land", _test_lake_depth)
	_run_test("vehicle net: an un-handshaked vehicle_intent is dropped; the host binds the sender and keeps scalar args", _test_intent_wire)
	_run_test("vehicle net: a forged vehicle position packet from a client changes nothing", _test_forged_position)
	_run_test("vehicle net: a client applies vehicle_added, vehicle_moved and vehicle_gone", _test_client_applies)
	_run_test("vehicle net: stepping a driven vehicle emits no vehicle_changed", _test_driven_no_per_step_change)
	_run_test("vehicle wiring: a rider aboard a beached boat on land has no boat cap (A9)", _test_speed_cap_on_land)

func _test_intent_wire() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([9]))
	var seen: Array = []
	var cb := func(action: String, args: Dictionary, pid: String) -> void: seen.append([action, args, pid])
	GameBus.vehicle_intent.connect(cb)
	n._route_c2h(9, { "type": "vehicle_intent", "action": "board", "args": { "id": "vehicle_1", "x": [1] }, "player_id": "p2" })
	assert_eq(seen.size(), 0, "an un-handshaked peer's intent is dropped")
	n.set_player_id(9, "p3")
	n._route_c2h(9, { "type": "vehicle_intent", "action": "place", "args": { "item": "Raft", "ox": 3.0, "oz": 0, "heading": 0.5, "x": [1], "y": "a".repeat(100) }, "player_id": "p1" })
	assert_eq(seen.size(), 1, "a handshaked peer's intent reaches the host")
	if seen.size() == 1:
		var got: Array = seen[0]
		assert_eq(got[0], "place", "the action is passed through")
		assert_eq(got[2], "p3", "the host binds the connection's player, not the payload's")
		assert_eq(got[1].keys().size(), 5, "only the scalar args are kept (item, ox, oz, heading, y), at most six")
		assert_false(got[1].has("x"), "a list arg is dropped")
		assert_eq(str(got[1].get("y", "")).length(), 64, "a long string arg is cut to 64 characters")
	GameBus.vehicle_intent.disconnect(cb)
	n.free()

func _test_forged_position() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([9]))
	n.set_player_id(9, "p3")
	var synced: Array = []
	var intents: Array = []
	var on_sync := func(action: String, entry: Dictionary) -> void: synced.append(action)
	var on_intent := func(action: String, args: Dictionary, pid: String) -> void: intents.append(action)
	GameBus.vehicle_synced.connect(on_sync)
	GameBus.vehicle_intent.connect(on_intent)
	var pos := { "x": 100.0, "y": 0.0, "z": 100.0 }
	n._route_c2h(9, { "type": "vehicle_moved", "vehicle": { "id": "vehicle_1", "pos": pos } })
	n._route_c2h(9, { "type": "vehicle_added", "vehicle": { "id": "vehicle_2", "kind": "boat", "pos": pos } })
	n._route_c2h(9, { "type": "vehicle_gone", "id": "vehicle_1" })
	assert_eq(synced, [], "a client's vehicle position or add or removal is not applied")
	assert_eq(intents, [], "and it is not read as an intent")
	GameBus.vehicle_synced.disconnect(on_sync)
	GameBus.vehicle_intent.disconnect(on_intent)
	n.free()

func _test_client_applies() -> void:
	var c := NetworkingSlice.new()
	add_child(c)
	c._role = NetworkingSlice.Role.CLIENT
	c.set_transport(MemoryTransport.new([1]))
	var seen: Array = []
	var on_sync := func(action: String, entry: Dictionary) -> void: seen.append([action, entry.get("id", "")])
	GameBus.vehicle_synced.connect(on_sync)
	var entry := { "id": "vehicle_1", "kind": "raft", "pos": [1.0, 0.0, 2.0], "heading": 0.0, "durability": 200.0, "seats": [] }
	c._route_h2c({ "type": "vehicle_added", "vehicle": entry })
	c._route_h2c({ "type": "vehicle_moved", "vehicle": entry })
	c._route_h2c({ "type": "vehicle_gone", "id": "vehicle_1" })
	c._route_h2c({ "type": "vehicle_added", "vehicle": "not a dictionary" })
	GameBus.vehicle_synced.disconnect(on_sync)
	assert_eq(seen, [["add", "vehicle_1"], ["move", "vehicle_1"], ["remove", "vehicle_1"]],
		"the host's add, move and gone reach the client; a malformed entry is ignored")
	c.free()

func _test_driven_no_per_step_change() -> void:
	var r := _wiring_rig()
	var s: Node = r["slice"]
	var vid: String = s.place("p1", "raft", Vector3.ZERO, 0.0)
	assert_eq(s.board("p1", vid), "", "p1 boards their raft")
	s.player_pos = func(_pid: String) -> Variant: return Vector3(200.0, 0.0, 0.0)
	var changed := [0]
	var on_changed := func(_id: String, _entry: Dictionary) -> void: changed[0] += 1
	GameBus.vehicle_changed.connect(on_changed)
	for i in 10:
		s.step(0.1)
	GameBus.vehicle_changed.disconnect(on_changed)
	assert_eq(changed[0], 0, "ten driven steps emit no vehicle_changed")
	assert_true(VehicleSlice.abs_x(s.get_vehicle(vid)["pos"]) > 3.0, "and the raft did move")
	_free_rig(r)

## A host root with networking (peer 5 is p1) and a wiring whose slice stands on a 2 m deep lake for all x.
func _wiring_rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	root._is_client = false
	root._is_server = false
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([5]))
	n.set_player_id(5, "p1")
	root._networking = n
	var w := VehicleWiring.new()
	w.root = root
	var s: Node = w.make_slice(root)
	s.depth_at = func(_x: float, _z: float) -> float: return 2.0
	s.level_at = func(_x: float, _z: float) -> float: return 0.0
	s.player_pos = func(_pid: String) -> Variant: return Vector3(1.0, 0.0, 0.0)
	return { "root": root, "net": n, "wiring": w, "slice": s }

func _test_speed_cap() -> void:
	var r := _wiring_rig()
	var w: VehicleWiring = r["wiring"]
	var s: Node = r["slice"]
	assert_eq(w.peer_speed_cap(5), 0.0, "a rider on foot has no boat cap")
	var vid: String = s.place("p1", "raft", Vector3.ZERO, 0.0)
	assert_eq(s.board("p1", vid), "", "p1 boards their own raft in reach")
	assert_true(w.is_aboard("p1"), "the wiring sees the rider aboard")
	assert_true(absf(w.peer_speed_cap(5) - 3.6 * 1.25) < 0.001,
		"aboard, the cap is the raft's 3.6 m/s water speed with slack (got %s)" % w.peer_speed_cap(5))
	s.disembark("p1")
	assert_eq(w.peer_speed_cap(5), 0.0, "off the boat the cap lifts again")
	_free_rig(r)

## A9: a rider aboard a boat that has beached on land walks: the boat's cap does not apply to them.
func _test_speed_cap_on_land() -> void:
	var r := _wiring_rig()
	var w: VehicleWiring = r["wiring"]
	var s: Node = r["slice"]
	var vid: String = s.place("p1", "raft", Vector3.ZERO, 0.0)
	assert_eq(s.board("p1", vid), "", "p1 boards the raft")
	assert_true(w.is_afloat("p1"), "over water the rider is afloat")
	s.depth_at = func(_x: float, _z: float) -> float: return 0.0
	assert_false(w.is_afloat("p1"), "beached on land the rider is aboard but not afloat")
	assert_eq(w.peer_speed_cap(5), 0.0, "on land the boat's cap does not apply (the walking cap does)")
	s.depth_at = func(_x: float, _z: float) -> float: return 2.0
	assert_true(absf(w.peer_speed_cap(5) - 3.6 * 1.25) < 0.001, "back on the water the boat's cap applies again")
	_free_rig(r)

## A real round trip: wiring.to_data -> save_world -> load_world_record -> wiring.load_record on a fresh rig. A far
## boat keeps its exact record, and the next boat id does not collide with a loaded one.
func _test_save_load() -> void:
	var r := _wiring_rig()
	var w: VehicleWiring = r["wiring"]
	var s: Node = r["slice"]
	var vid: String = s.place("p1", "boat", Vector3(3000010.0, 0.0, 4.0), 0.5, 750.0)
	assert_false(vid == "", "a boat is placed far from the origin")
	var before: Dictionary = s.world_record(vid)
	var source := FileAccess.get_file_as_string("res://src/persistence/persistence_wiring.gd")
	assert_true(source.contains("root._vehicle_wiring.to_data()"), "the save job calls the vehicle wiring")
	assert_true(source.contains("root._vehicle_wiring.load_record(root._loaded_world)"), "and the world load calls load_record")
	var dir := "user://saves/test_vehicle_roundtrip/"
	_wipe_dir(dir)
	var persist := PersistenceSlice.new()
	add_child(persist)
	persist.server_save_dir = dir
	assert_eq(persist.save_world({ "vehicles": w.to_data() }, false), OK, "the world record writes")
	var loaded := persist.load_world_record()
	var r2 := _wiring_rig()
	var w2: VehicleWiring = r2["wiring"]
	w2.load_record(loaded)
	var s2: Node = r2["slice"]
	var back: Dictionary = s2.get_vehicle(vid)
	assert_eq(back.get("kind", ""), "boat", "the boat comes back as a boat")
	assert_eq(s2.world_record(vid), before, "at the same exact place, to the last bit")
	assert_eq(back.get("durability", 0.0), 750.0, "with its durability")
	var next := str(s2.place("p1", "raft", Vector3(3000010.0, 0.0, 40.0), 0.0))
	assert_false(next == "" or next == vid, "a boat placed after the load takes a fresh id")
	persist.free()
	_wipe_dir(dir)
	_free_rig(r)
	_free_rig(r2)

func _test_lake_depth() -> void:
	var lake := _first_lake()
	assert_false(lake.is_empty(), "the window holds a lake")
	if lake.is_empty():
		return
	var terrain := TerrainSlice.new()
	terrain.set_world_seed(SEED)
	var root: GameRoot = GameRoot.new()
	root._terrain = terrain
	var w := VehicleWiring.new()
	w.root = root
	var s: Node = w.make_slice(root)
	var depth: float = s.depth_at.call(lake["x"], lake["z"])
	assert_true(depth > 0.0, "the lake centre holds water (got %s m)" % depth)
	assert_eq(s.depth_at.call(WorldShape.SPAWN_CENTER.x, WorldShape.SPAWN_CENTER.y), 0.0, "dry land holds none")
	s.free()
	root.free()
	terrain.free()

func _first_lake() -> Dictionary:
	for cz in range(LAKE_WINDOW.y, LAKE_WINDOW.y + 64):
		for cx in range(LAKE_WINDOW.x, LAKE_WINDOW.x + 64):
			var lakes: Array = Hydrology.features_for_chunk(Vector2i(cx, cz), SEED)["lakes"]
			if not lakes.is_empty():
				return lakes[0]
	return {}

## Frees a `_wiring_rig` (its slice, networking and root).
func _free_rig(r: Dictionary) -> void:
	(r["slice"] as Node).free()
	(r["net"] as Node).free()
	(r["root"] as Node).free()
