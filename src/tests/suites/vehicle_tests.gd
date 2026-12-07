extends "res://src/tests/test_support.gd"
## Phase 234 — boats: a vehicle goes only where the water is deep enough for its draft; a raft on a lake is boarded,
## driven at the fabric speed and beaches at the shore, which takes a passenger who walks on off it; boarding is
## refused out of reach, for someone else's empty vehicle, when full, and too fast; a saved boat keeps its place,
## heading and durability; placing takes one item and picking up returns it; every label and refusal key is in
## both catalog columns; the water depth rule.

const VehicleSlice := preload("res://src/world/vehicle_slice.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const I18n := preload("res://src/core/i18n.gd")
const Hotbar := preload("res://src/ui/hotbar.gd")
const InteractTarget := preload("res://src/player/interact_target.gd")
const InteractInput := preload("res://src/player/interact_input.gd")
const VehicleInput := preload("res://src/player/vehicle_input.gd")

var _players: Dictionary = {}
var _resolved: Array = []
## Players the same-clan fixture counts as one clan.
var _clan_members: Array = []

func register() -> void:
	_run_test("vehicle: placing on dry land or water shallower than the draft is refused", _test_vehicle_refusals)
	_run_test("vehicle: a raft on a lake is boarded, driven at the fabric speed and beaches at the shore", _test_vehicle_drive_beaches)
	_run_test("vehicle: boarding out of reach, someone else's empty vehicle and fast intents are refused", _test_vehicle_board_refusals)
	_run_test("vehicle: a passenger boards the second seat and moves with the boat; a third is refused as full", _test_vehicle_passenger_seat)
	_run_test("vehicle: a saved and reloaded world keeps a boat's position, heading and durability; picking it up returns the item", _test_vehicle_persistence)
	_run_test("vehicle: a 50 kg pack takes a boat (its 120 kg rides on its hull, the details still say 120 kg)", _test_vehicle_boat_pack_weight)
	_run_test("vehicle: a raft 3,000,000 m from the origin moves exactly its step (a float32 Vector3 would lose it)", _test_vehicle_far_from_origin)
	_run_test("vehicle: placing pays one item; pick up refuses a stranger and an occupied vehicle", _test_vehicle_place_and_pick_up)
	_run_test("vehicle: the heading follows travel and seats stay aft of the helm", _test_vehicle_heading_and_seats)
	_run_test("vehicle: when the driver leaves the first passenger takes the wheel and is told so", _test_vehicle_promotion)
	_run_test("vehicle: only the owner or a clan member may board, even while the owner is aboard", _test_vehicle_owner_or_clan)
	_run_test("vehicle: a downed player may not board (silently), and a rider who goes down is taken off", _test_vehicle_downed)
	_run_test("vehicle: the entry carries the owner only through a redaction", _test_vehicle_entry_owner)
	_run_test("vehicle: every vehicle label and refusal key exists in en and pt_BR", _test_vehicle_catalog)
	_run_test("vehicle: water depth is zero on land and over a dug pit, level minus ground over water", _test_vehicle_water_depth)
	_run_test("vehicle input: a vehicle item is a hotbar vehicle kind", _test_vehicle_hotbar_kind)
	_run_test("vehicle input: E offers board/disembark and acts with vehicle_intent", _test_vehicle_interact)
	_run_test("vehicle input: a click request carries the item and a flat offset", _test_vehicle_click_request)
	_run_test("vehicle: a driver within the deadband holds the boat still; a worn-out boat no longer sails", _test_vehicle_deadband_and_wear)
	_run_test("vehicle: a rider already aboard boarding another is refused silently, not as occupied", _test_vehicle_already_aboard)
	_run_test("vehicle: the next id survives a reload, so a picked-up vehicle's id is not reused", _test_vehicle_next_id)
	_run_test("vehicle: afloat a rider moves at exactly the water speed, on land at their own speed", _test_vehicle_aboard_speed)
	_run_test("vehicle: a rooted or carrying rider afloat does not move at the boat's full speed", _test_vehicle_aboard_speed_held)
	_run_test("vehicle: a rebase places each hull from its record relative to the new origin chunk", _test_vehicle_mesh_origin)
	_run_test("vehicle: an exact rider record 5,000,000 m out inside the deadband holds the raft still; one a metre off moves it", _test_vehicle_exact_rider_far)
	_run_test("vehicle: a driver doubling back turns the hull at the turn rate; an aft seat moves no more than the turn allows", _test_vehicle_turn_rate)
	_run_test("vehicle: a downed owner cannot place or pick up (silently)", _test_vehicle_downed_place_pick)
	_run_test("vehicle input: a hotbar selection made before attach arms the click", _test_vehicle_input_preselected)
	_run_test("vehicle: placing from an exact rider record 5,000,000 m out puts the hull exactly its offset away", _test_vehicle_place_exact_far)
	_run_test("vehicle: a malformed rider record is no position", _test_vehicle_malformed_rider)
	_run_test("vehicle: is_afloat reads an exact record far from the origin", _test_vehicle_afloat_exact_far)

## Lake: deep water on x in [0, 30], a shallow shelf (0.2 m) on (30, 32], a 0.5 m patch on [40, 42], dry land elsewhere.
func _depth(x: float, _z: float) -> float:
	if x >= 0.0 and x <= 30.0:
		return 2.0
	if x > 30.0 and x <= 32.0:
		return 0.2
	if x >= 40.0 and x <= 42.0:
		return 0.5
	return 0.0

func _rig() -> Node:
	_players = {}
	_resolved = []
	_clan_members = []
	var v: Node = VehicleSlice.new()
	v.depth_at = func(x: float, z: float) -> float: return _depth(x, z)
	v.level_at = func(_x: float, _z: float) -> float: return 0.0
	v.player_pos = func(pid: String) -> Variant: return _players.get(pid, null)
	v.same_clan = func(a: String, b: String) -> bool: return _clan_members.has(a) and _clan_members.has(b)
	var t := [0.0]
	v.mono_sec = func() -> float: return t[0]
	v.set_meta("clock", t)
	add_child(v)
	if not GameBus.vehicle_resolved.is_connected(_on_resolved):
		GameBus.vehicle_resolved.connect(_on_resolved)
	return v

func _drop(v: Node) -> void:
	if GameBus.vehicle_resolved.is_connected(_on_resolved):
		GameBus.vehicle_resolved.disconnect(_on_resolved)
	v.free()

func _on_resolved(pid: String, action: String, ok: bool, reason: String) -> void:
	_resolved.append([pid, action, ok, reason])

func _clock(v: Node) -> Array:
	return v.get_meta("clock")

func _test_vehicle_refusals() -> void:
	var v := _rig()
	assert_eq(VehicleRules.kind_for_item("Raft"), "raft", "the raft item places a raft")
	assert_eq(VehicleRules.kind_for_item("Boat"), "boat", "the boat item places a boat")
	assert_eq(VehicleRules.kind_for_item("Stone"), "", "a stone places nothing")
	assert_eq(v.place_refusal("raft", Vector3(-5, 0, 0)), "on_land", "dry land refuses a raft")
	assert_eq(v.place_refusal("raft", Vector3(31, 0, 0)), "too_shallow", "0.2 m under a raft's 0.3 m draft is refused")
	assert_eq(v.place_refusal("boat", Vector3(41, 0, 0)), "too_shallow", "0.5 m under a boat's 0.8 m draft is refused")
	assert_eq(v.place_refusal("raft", Vector3(41, 0, 0)), "", "0.5 m is deep enough for a raft")
	assert_eq(v.place_refusal("raft", Vector3(10, 0, 0)), "", "deep water takes a raft")
	assert_eq(v.place("p1", "raft", Vector3(-5, 0, 0), 0.0), "", "a refused place makes no vehicle")
	assert_eq(v.all_vehicles().size(), 0, "nothing was placed")
	_drop(v)

## A record's position as a Vector3 for the small-coordinate assertions here (a Vector3 is float32: use the record for
## anything far from the origin).
static func _at(rec: Dictionary) -> Vector3:
	var local: Vector3 = rec["local"]
	return Vector3(VehicleSlice.abs_x(rec), local.y, VehicleSlice.abs_z(rec))

func _seat(v: Node, pid: String) -> Vector3:
	return _at(v.seat_record(pid))

func _test_vehicle_drive_beaches() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), PI * 0.5)
	_players["p1"] = Vector3(2, 0, 0)
	assert_eq(v.board("p1", vid), "", "the owner boards a raft beside them")
	_players["p1"] = Vector3(200, 0, 0)
	for i in 10:
		v.step(0.1)
	var pos := _at(v.world_record(vid))
	assert_true(absf(pos.x - 5.6) < 1e-3, "ten tenths of a second at 3.6 m/s moved the raft 3.6 m (x %f)" % pos.x)
	for i in 200:
		v.step(0.1)
	pos = _at(v.world_record(vid))
	assert_true(pos.x < 30.0, "the raft stopped at the shore (x %f)" % pos.x)
	assert_true(v.drive(vid, Vector3(200, 0, 0), 0.1) == false, "one more step onto the shallows does not move")
	assert_true(_at(v.world_record(vid)) == pos, "and the raft stays where it beached")
	assert_true(v.get_vehicle(vid)["durability"] < 200.0, "the miles it covered wore it down")
	v.validate_riders()
	assert_false(v.is_aboard("p1"), "the driver walked on, out of reach of the seat, and is taken off")
	_drop(v)

func _test_vehicle_board_refusals() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	_players["p2"] = Vector3(100, 0, 0)
	assert_eq(v.board("p2", vid), "out_of_reach", "a raft far off is out of reach")
	assert_eq(VehicleRules.refusal_key("out_of_reach"), "vehicle.refuse.out_of_reach", "out of reach has its key")
	_players["p3"] = Vector3(2, 0, 0)
	assert_eq(v.board("p3", vid), "not_owner", "a stranger may not take the owner's empty raft")
	assert_eq(VehicleRules.refusal_key("not_owner"), "vehicle.refuse.not_owner", "not owner has its key")
	# Intents: the second one within the gap is rate limited.
	var clock := _clock(v)
	_players["p1"] = Vector3(2, 0, 0)
	GameBus.vehicle_intent.emit("board", { "id": vid }, "p1")
	GameBus.vehicle_intent.emit("disembark", {}, "p1")
	assert_eq(_resolved.size(), 2, "both intents were answered")
	assert_eq(_resolved[0], ["p1", "board", true, ""], "the owner boards through the intent")
	assert_eq(_resolved[1][3], "rate", "a second intent within the gap is rate limited")
	clock[0] = 0.3
	GameBus.vehicle_intent.emit("disembark", {}, "p1")
	assert_eq(_resolved[2], ["p1", "disembark", true, ""], "after the gap the same player gets off")
	_drop(v)

func _test_vehicle_passenger_seat() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), -PI * 0.5)
	_players["p1"] = Vector3(2, 0, 0)
	_players["p2"] = Vector3(2, 0, 0)
	_players["p3"] = Vector3(2, 0, 0)
	_clan_members = ["p1", "p2", "p3"]
	assert_eq(v.board("p1", vid), "", "the owner takes the driver's seat")
	assert_eq(v.board("p2", vid), "", "a passenger boards the second seat of a raft")
	assert_eq(v.seat_of("p2"), 1, "the passenger holds seat 1")
	assert_eq(v.board("p3", vid), "full", "a third person finds the raft full")
	assert_eq(VehicleRules.refusal_key("full"), "vehicle.refuse.full", "full has its key")
	var before := _seat(v, "p2")
	var hull_before := _at(v.world_record(vid))
	_players["p1"] = Vector3(200, 0, 0)
	_players["p2"] = Vector3(200, 0, 0)
	v.step(0.1)
	var after := _seat(v, "p2")
	var hull_after := _at(v.world_record(vid))
	assert_false(v.seat_record("p2").is_empty(), "the passenger has a seat")
	var seat_delta: Vector3 = after - before
	assert_true((seat_delta - (hull_after - hull_before)).length() < 1e-3, "the passenger moved with the boat")
	_drop(v)

func _test_vehicle_persistence() -> void:
	var dir := "user://saves/test_vehicles/"
	_wipe_dir(dir)
	var a := _rig()
	var vid: String = a.place("p1", "boat", Vector3(2, 0, 0), 0.4, 150.0)
	var saved: Array = a.to_data()
	var store := PersistenceSlice.new()
	add_child(store)
	store.server_save_dir = dir
	assert_eq(store.save_world({ "vehicles": saved }, false), OK, "the world with a raft writes")
	var world: Dictionary = store.load_world()
	assert_true(world.has("vehicles"), "the raft comes back with the world")
	var inv := InventorySlice.new()
	add_child(inv)
	var b := _rig()
	b.from_data(world.get("vehicles", []))
	assert_eq(b.all_vehicles(), [vid], "the reloaded world has the same boat")
	var got: Dictionary = b.get_vehicle(vid)
	var pos := _at(got["pos"])
	assert_true(pos.is_equal_approx(Vector3(2, 0, 0)), "the boat keeps its place")
	assert_true(absf(float(got["heading"]) - 0.4) < 1e-6, "and its heading")
	assert_true(absf(float(got["durability"]) - 150.0) < 1e-6, "and its durability")
	assert_eq(str(got["owner"]), "p1", "and its owner")
	_players["p1"] = Vector3(2, 0, 0)
	b.inventory_of = func(pid: String) -> Variant: return inv if pid == "p1" else null
	assert_eq(b.pick_up("p1", vid), "", "the owner picks the boat up")
	assert_eq(inv.get_item_count("Boat"), 1, "the boat is back in the owner's inventory")
	assert_eq(inv.get_durability_values("Boat"), [150.0], "with its durability")
	assert_eq(b.all_vehicles().size(), 0, "and it is no longer in the world")
	store.free()
	inv.free()
	_drop(a)
	_drop(b)

## A10: a vehicle item takes a pack slot but no pack weight: a boat (120 kg) fits the 50 kg pack, and the pack's weight
## sums (add, craft pre-flight) agree, while the details panel still reads its 120 kg.
func _test_vehicle_boat_pack_weight() -> void:
	var inv := InventorySlice.new()
	add_child(inv)
	assert_eq(inv.get_max_weight(), 50.0, "the pack carries 50 kg")
	assert_true(inv.can_add_items({ "Boat": 1 }), "a 50 kg pack takes a boat")
	assert_true(inv.add_item("Boat", 1, [750.0]), "the boat goes into the pack")
	assert_true(absf(inv.get_current_weight()) < 1e-6, "and the pack does not carry its weight")
	assert_true(absf(inv.item_weight("Boat") - 120.0) < 1e-6, "the details still say 120 kg")
	inv.free()

## A8: a raft 3,000,000 m out keeps its exact record: one 0.1 s step at 3.6 m/s moves it 0.36 m (a float32 Vector3
## cannot hold a 0.36 m step there, where its grain is 0.25 m).
func _test_vehicle_far_from_origin() -> void:
	var v := _rig()
	v.depth_at = func(_x: float, _z: float) -> float: return 2.0
	var far := 3000000.0
	var vid: String = v.place("p1", "raft", Vector3(far + 1.0, 0.0, 0.0), 0.0)
	assert_false(vid == "", "a raft is placed far from the origin")
	_players["p1"] = Vector3(far + 1.0, 0.0, 0.0)
	assert_eq(v.board("p1", vid), "", "the owner boards there")
	_players["p1"] = Vector3(far + 1000.0, 0.0, 0.0)
	var before: Dictionary = v.world_record(vid)
	v.step(0.1)
	var after: Dictionary = v.world_record(vid)
	var moved := WorldPos.offset_between(before, after)
	assert_true(absf(Vector2(moved.x, moved.z).length() - 0.36) < 1e-3, "the raft moved 0.36 m (got %f)" % Vector2(moved.x, moved.z).length())
	assert_true(absf(VehicleSlice.abs_x(after) - (far + 1.36)) < 1e-6, "and it sits at x = 3,000,001.36 m")
	_drop(v)

func _test_vehicle_place_and_pick_up() -> void:
	var v := _rig()
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("Raft", 1)
	v.inventory_of = func(pid: String) -> Variant: return inv if pid == "p1" else null
	_players["p1"] = Vector3(2, 0, 0)
	_players["p2"] = Vector3(2, 0, 0)
	assert_eq(v.place_from("p2", "Raft", Vector3(1, 0, 0), 0.0), "no_item", "a player without the item places nothing")
	assert_eq(v.place_from("p1", "Raft", Vector3(1, 0, 0), 0.0), "", "the owner places the raft from the item")
	assert_eq(inv.get_item_count("Raft"), 0, "placing paid the one item")
	assert_eq(v.all_vehicles().size(), 1, "and the raft is on the water")
	var vid: String = v.all_vehicles()[0]
	assert_eq(v.pick_up("p2", vid), "not_owner", "a stranger cannot pick the raft up")
	assert_eq(v.board("p1", vid), "", "the owner boards")
	assert_eq(v.pick_up("p1", vid), "occupied", "an occupied raft is not picked up")
	# A boat weighs 120 kg (fabric data) against the pack's 50 kg, but a vehicle rides on its own hull (Phase 234 A10):
	# it takes a slot and no pack weight, so the owner picks it up.
	var boat: String = v.place("p1", "boat", Vector3(3, 0, 0), 0.0)
	_players["p1"] = Vector3(3, 0, 0)
	assert_true(boat != "", "the owner places a boat beside the raft")
	assert_eq(v.pick_up("p1", boat), "", "a 120 kg boat fits the default 50 kg pack")
	inv.free()
	_drop(v)

func _test_vehicle_heading_and_seats() -> void:
	var v := _rig()
	_players["p1"] = Vector3(2, 0, 0)
	_players["p2"] = Vector3(2, 0, 0)
	_clan_members = ["p1", "p2"]
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), atan2(-1.0, 0.0))
	assert_eq(v.board("p1", vid), "", "the owner takes the helm")
	assert_eq(v.board("p2", vid), "", "a passenger boards the second seat")
	var h0 := float(v.get_vehicle(vid)["heading"])
	var helm0 := _seat(v, "p1")
	var aft0 := _seat(v, "p2")
	assert_true(aft0.x < helm0.x, "before the run seat 1 is aft of the helm (bow faces +X)")
	_players["p1"] = Vector3(200, 0, 0)
	_players["p2"] = Vector3(200, 0, 0)
	for i in 10:
		v.step(0.1)
	var moved := _at(v.world_record(vid))
	assert_true(moved.x > 2.0, "the raft ran toward +X (x %f)" % moved.x)
	assert_true(absf(float(v.get_vehicle(vid)["heading"]) - h0) < 1e-4, "the heading still faces +X after the run")
	var helm1 := _seat(v, "p1")
	var aft1 := _seat(v, "p2")
	assert_true(aft1.x < helm1.x, "after the run seat 1 is still aft of the helm")
	_drop(v)

func _test_vehicle_promotion() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	_players["p1"] = Vector3(2, 0, 0)
	_players["p2"] = Vector3(2, 0, 0)
	_clan_members = ["p1", "p2"]
	assert_eq(v.board("p1", vid), "", "the owner takes the helm")
	assert_eq(v.board("p2", vid), "", "a passenger boards")
	_resolved = []
	v.disembark("p1")
	assert_eq(v.seat_of("p2"), 0, "the passenger takes the wheel")
	assert_eq(_resolved, [["p2", "board", true, ""]], "and is told they boarded at the helm")
	_drop(v)

func _test_vehicle_owner_or_clan() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	_players["p1"] = Vector3(2, 0, 0)
	_players["p3"] = Vector3(2, 0, 0)
	assert_eq(v.board("p1", vid), "", "the owner boards")
	assert_eq(v.board("p3", vid), "not_owner", "a stranger is refused even while the owner is aboard")
	assert_false(v.is_aboard("p3"), "and is not seated")
	_drop(v)

func _test_vehicle_downed() -> void:
	var v := _rig()
	var down := { }
	v.rider_downed = func(pid: String) -> bool: return down.has(pid)
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	_players["p1"] = Vector3(2, 0, 0)
	_players["p2"] = Vector3(2, 0, 0)
	_clan_members = ["p1", "p2"]
	down["p2"] = true
	assert_eq(v.board("p2", vid), "downed", "a downed clan member may not board")
	assert_true("downed" in VehicleSlice.SILENT, "and the refusal is silent (the player gets no notice)")
	assert_eq(v.board("p1", vid), "", "the owner boards")
	down["p1"] = true
	v.validate_riders()
	assert_false(v.is_aboard("p1"), "a rider who goes down is taken off")
	_drop(v)

func _test_vehicle_entry_owner() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	assert_false(v.entry(vid).has("owner"), "with no redaction the owner stays off the entry")
	var redact := func(_pid: String) -> String: return "handle"
	var e: Dictionary = v.entry(vid, redact)
	assert_eq(e.get("owner", ""), "handle", "through a redaction the owner is the handle")
	assert_false(str(e).contains("p1"), "and the raw owner id is nowhere in the entry")
	_drop(v)

func _test_vehicle_catalog() -> void:
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	var cols: Dictionary = parsed["catalog"]
	var keys: Array = []
	for name: String in ["board", "disembark", "pick_up", "seats", "durability"]:
		keys.append(VehicleRules.label_key(name))
	for code: String in VehicleSlice.REASONS:
		keys.append(VehicleRules.refusal_key(code))
	keys.append("vehicle.refuse.cap")   # the wiring words the owned-vehicle cap itself
	keys.append("vehicle.refuse.no_item")   # and a placement with no vessel in the pack
	for key: String in keys:
		assert_true(key != "", "%s is named by the fabric" % key)
		assert_true((cols["en"] as Dictionary).has(key), "%s has an English line" % key)
		assert_true((cols["pt_BR"] as Dictionary).has(key), "%s has a pt_BR line" % key)

func _test_vehicle_water_depth() -> void:
	assert_eq(VehicleRules.water_depth(0.0, 1.0, 1.0), 0.0, "dry land is no water")
	assert_eq(VehicleRules.water_depth(2.0, 3.0, 1.0), 0.0, "a level under the natural ground is no water")
	assert_eq(VehicleRules.water_depth(2.0, 0.0, 0.0), 2.0, "water over level ground is the level minus the ground")
	assert_eq(VehicleRules.water_depth(2.0, 0.0, -1.5), 3.5, "a dug pit deepens the water over it")
	assert_eq(VehicleRules.water_depth(2.0, 0.0, 5.0), 0.0, "ground above the level has no water over it")
	assert_eq(VehicleRules.water_depth(NAN, 0.0, 0.0), 0.0, "a NaN level has no water")

func _test_vehicle_hotbar_kind() -> void:
	assert_eq(Hotbar.kind_of("Raft", GameData.MATERIALS, ""), Hotbar.KIND_VEHICLE, "a raft is a vehicle box")
	assert_eq(Hotbar.kind_of("Boat", GameData.MATERIALS, ""), Hotbar.KIND_VEHICLE, "a boat is a vehicle box")
	assert_true(Hotbar.kind_of("Stone", GameData.MATERIALS, "") != Hotbar.KIND_VEHICLE, "a stone is not a vehicle box")

func _test_vehicle_interact() -> void:
	var vs := [{ "id": "vehicle_1", "pos": Vector3(1.0, 0.0, 0.0), "aboard": false }]
	var c: Array = InteractTarget.gather(Vector3.ZERO, [], [], vs)
	assert_eq(c.size(), 1, "a boat in reach is a candidate")
	assert_eq(c[0]["kind"], "vehicle", "the candidate is a vehicle")
	assert_eq(c[0]["name_key"], "vehicle.board", "on foot E offers to board")
	vs[0]["aboard"] = true
	assert_eq(InteractTarget.gather(Vector3.ZERO, [], [], vs)[0]["name_key"], "vehicle.disembark", "aboard E offers to disembark")
	var last_seat := VehicleSlice.seat_offset(0.3, 3)   # the boat's back seat, a full reach aft of the helm
	assert_eq(InteractTarget.gather(Vector3(1.0, 0.0, 0.0) + last_seat + Vector3(0.0, 0.01, 0.0), [], [], vs).size(), 1,
		"a rider in the last seat is always offered to disembark, however the reach rounds")
	vs[0]["aboard"] = false
	assert_eq(InteractTarget.gather(Vector3(10.0, 0.0, 0.0), [], [], vs).size(), 0, "a boat out of reach is no candidate")
	vs[0]["aboard"] = true
	var sent: Array = []
	var rec := func(action: String, args: Dictionary, pid: String) -> void: sent.append([action, args, pid])
	GameBus.vehicle_intent.connect(rec)
	InteractInput.act({ "kind": "vehicle", "id": "vehicle_1", "aboard": false }, false, false)
	InteractInput.act({ "kind": "vehicle", "id": "vehicle_1", "aboard": true }, false, false)
	InteractInput.act({ "kind": "vehicle", "id": "vehicle_1", "aboard": false }, true, false)
	GameBus.vehicle_intent.disconnect(rec)
	assert_eq(sent.size(), 3, "three E presses sent three intents")
	assert_eq(sent[0], ["board", { "id": "vehicle_1" }, ""], "E on foot boards the boat")
	assert_eq(sent[1], ["disembark", {}, ""], "E aboard disembarks")
	assert_eq(sent[2], ["pick_up", { "id": "vehicle_1" }, ""], "Shift+E picks the boat up")

func _test_vehicle_click_request() -> void:
	var r: Dictionary = VehicleInput.request("Raft", Vector3(0.0, 5.0, -1.0))
	assert_eq(r["item"], "Raft", "the request names the item")
	assert_true(absf(float(r["ox"])) < 0.001 and absf(float(r["oz"]) + VehicleInput.PLACE_AHEAD_M) < 0.001, "3 m ahead along the flat forward")
	assert_true(absf(float(r["heading"])) < 0.001, "facing -Z the boat's heading is 0")
	r = VehicleInput.request("Boat", Vector3(1.0, 0.0, 0.0))
	assert_true(absf(float(r["ox"]) - VehicleInput.PLACE_AHEAD_M) < 0.001 and absf(float(r["oz"])) < 0.001, "facing +X the offset is along +X")
	assert_true(absf(float(r["heading"]) + PI * 0.5) < 0.001, "facing +X the bow heading is -PI/2 (seat offsets agree)")
	assert_true(absf(float(VehicleInput.request("Boat", Vector3.UP)["oz"]) + VehicleInput.PLACE_AHEAD_M) < 0.001, "a straight-up camera falls back to -Z")

func _test_vehicle_deadband_and_wear() -> void:
	var v := _rig()
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	var start := _at(v.world_record(vid))
	assert_false(v.drive(vid, start + Vector3(VehicleSlice.DRIVE_DEADBAND * 0.5, 0, 0), 0.1), "a target inside the deadband does not move the raft")
	assert_true(_at(v.world_record(vid)) == start, "and the raft has not moved")
	assert_true(v.drive(vid, Vector3(20, 0, 0), 0.1), "a target further off moves it")
	v.get_vehicle(vid)["durability"] = 0.0
	var worn := _at(v.world_record(vid))
	assert_false(v.drive(vid, Vector3(20, 0, 0), 0.1), "a worn-out raft does not sail")
	assert_true(_at(v.world_record(vid)) == worn, "and stays where it is")
	_drop(v)

func _test_vehicle_already_aboard() -> void:
	var v := _rig()
	var a: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	var b: String = v.place("p1", "raft", Vector3(3, 0, 0), 0.0)
	_players["p1"] = Vector3(2, 0, 0)
	assert_eq(v.board("p1", a), "", "the owner boards the first raft")
	assert_eq(v.board("p1", b), "already_aboard", "boarding a second raft while aboard is its own code")
	assert_true("already_aboard" in VehicleSlice.SILENT, "and it is silent, not 'someone is aboard'")
	assert_eq(v.seat_of("p1"), 0, "the rider keeps the helm of the first raft")
	_drop(v)

func _test_vehicle_next_id() -> void:
	var a := _rig()
	var first: String = a.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	var second: String = a.place("p1", "raft", Vector3(3, 0, 0), 0.0)
	var saved: Array = a.to_data().filter(func(e: Dictionary) -> bool: return str(e["id"]) == first)
	var next: int = a.next_id()
	_drop(a)
	var b := _rig()
	b.from_data(saved)
	b.restore_next_id(next)
	var third: String = b.place("p1", "raft", Vector3(4, 0, 0), 0.0)
	assert_true(third != second and third != first, "a new vehicle after the reload takes a fresh id (%s)" % third)
	_drop(b)

func _test_vehicle_aboard_speed() -> void:
	assert_eq(VehicleRules.aboard_speed(4.5, 3.6, true), 3.6, "afloat a wading rider moves at the raft's speed, not faster")
	assert_eq(VehicleRules.aboard_speed(2.7 * 1.3, 3.6, true), 3.6, "a speed bonus does not carry the rider past the boat")
	assert_eq(VehicleRules.aboard_speed(4.5, 3.6, false), 4.5, "a beached rider walks at their own speed")
	assert_eq(VehicleRules.aboard_speed(4.5, 0.0, true), 4.5, "on foot in water the body's own speed stands")

## The player's `_move` passes the boat speed through `held_speed` and the carry factor before `aboard_speed`.
func _test_vehicle_aboard_speed_held() -> void:
	var PlayerSlice := preload("res://src/player/player_slice.gd")
	assert_eq(VehicleRules.aboard_speed(PlayerSlice.held_speed(4.5, true), PlayerSlice.held_speed(3.6, true), true), 0.0,
		"an immobilized rider afloat stays still")
	assert_eq(VehicleRules.aboard_speed(4.5 * 0.5, PlayerSlice.held_speed(3.6, false) * 0.5, true), 1.8,
		"a rider carrying a load afloat moves at the boat's speed times the carry factor")

func _test_vehicle_mesh_origin() -> void:
	var v: Node = _rig()
	v.render_visuals = true
	_players["p1"] = Vector3(0.0, 0.0, 0.0)
	var far := Vector2i(40000, -40000)
	v.from_data([{ "id": "vehicle_1", "kind": "raft", "owner": "p1", "pos": { "chunk": [far.x, far.y], "local": [1.25, 0.5, 2.75] },
		"heading": 0.0, "durability": 100.0, "seats": [""] }])
	v.shift_scene_to_origin(Vector3.ZERO, far)
	var mi: Node3D = null
	for c in v.get_children():
		if c is MeshInstance3D:
			mi = c
	assert_true(mi != null, "a placed hull has a mesh")
	if mi != null:
		assert_eq(mi.position, Vector3(1.25, 0.5, 2.75), "the hull sits at its exact local offset from the new origin chunk")
	_drop(v)

func _test_vehicle_exact_rider_far() -> void:
	var v := _rig()
	v.depth_at = func(_x: float, _z: float) -> float: return 2.0
	var far := 5000000.0
	var vid: String = v.place("p1", "raft", Vector3(far + 1.0, 0.0, 0.0), 0.0)
	assert_false(vid == "", "a raft is placed 5,000,000 m out")
	_players["p1"] = WorldPos.from_world(far + 1.0, 0.0, 0.0)
	assert_eq(v.board("p1", vid), "", "the owner boards there")
	var rec: Dictionary = v.world_record(vid)
	_players["p1"] = WorldPos.from_world(VehicleSlice.abs_x(rec) + 0.1, 0.0, VehicleSlice.abs_z(rec))
	var before: Dictionary = v.world_record(vid)
	assert_false(v.drive(vid, _players["p1"], 0.1), "a rider 0.1 m off, inside the deadband, holds the raft still")
	assert_true(WorldPos.offset_between(before, v.world_record(vid)).length() == 0.0, "and the record has not moved")
	_players["p1"] = WorldPos.from_world(VehicleSlice.abs_x(rec) + 1.0, 0.0, VehicleSlice.abs_z(rec))
	assert_true(v.drive(vid, _players["p1"], 0.1), "a rider a metre off moves it")
	var moved := WorldPos.offset_between(before, v.world_record(vid))
	assert_true(Vector2(moved.x, moved.z).length() > 0.0, "and the record moved (%f m)" % Vector2(moved.x, moved.z).length())
	_drop(v)

## Placing from an exact rider record far out: the hull sits exactly the offset away (a float32 Vector3 would round it).
func _test_vehicle_place_exact_far() -> void:
	var v := _rig()
	v.depth_at = func(_x: float, _z: float) -> float: return 2.0
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("Raft", 1)
	v.inventory_of = func(pid: String) -> Variant: return inv if pid == "p1" else null
	var rider := WorldPos.from_world(5000000.25, 0.0, 0.0)
	_players["p1"] = rider
	assert_eq(v.place_from("p1", "Raft", Vector3(1.5, 0, 0), 0.0), "", "the owner places a raft beside them out there")
	assert_eq(v.all_vehicles().size(), 1, "and the raft is on the water")
	var rec: Dictionary = v.world_record(v.all_vehicles()[0])
	var off := WorldPos.offset_between(rider, rec)
	assert_true(absf(off.x - 1.5) < 1e-3, "the hull is 1.5 m east of the rider (got %f)" % off.x)
	assert_true(absf(off.z) < 1e-3, "and not north or south of them (got %f)" % off.z)
	inv.free()
	_drop(v)

## A rider position that is not a well-formed finite record is no position at all (it can come from a peer).
func _test_vehicle_malformed_rider() -> void:
	var v := _rig()
	v.depth_at = func(_x: float, _z: float) -> float: return 2.0
	for bad: Variant in [{ "chunk": "x", "local": Vector3.ZERO }, { "chunk": Vector2i.ZERO, "local": [1, 2, 3] },
			{ "chunk": Vector2i.ZERO, "local": Vector3(NAN, 0, 0) }, null, "abc"]:
		assert_true(VehicleSlice.rider_record(bad).is_empty(), "a malformed rider record (%s) is no position" % str(bad))
	var good := { "chunk": Vector2i.ZERO, "local": Vector3(2, 0, 0) }
	assert_eq(VehicleSlice.rider_record(good), good, "a good record is its own position")
	_players["p1"] = good
	var vid: String = v.place("p1", "raft", Vector3(2, 0, 0), 0.0)
	assert_eq(v.board("p1", vid), "", "the owner boards with a good record")
	assert_true(v.is_afloat("p1"), "afloat on a good record")
	_players["p1"] = { "chunk": Vector2i.ZERO, "local": Vector3(NAN, 0, 0) }
	assert_false(v.is_afloat("p1"), "an aboard rider with a malformed record is not afloat")
	_players["p2"] = { "chunk": "x", "local": Vector3(2, 0, 0) }
	assert_eq(v.board("p2", vid), "out_of_reach", "a malformed record cannot board")
	_drop(v)

## A rider's exact record far out decides whether the water is under them (a float32 position would round it).
func _test_vehicle_afloat_exact_far() -> void:
	var v := _rig()
	v.depth_at = func(x: float, _z: float) -> float: return 2.0 if x > 4999999.0 else 0.0
	var vid: String = v.place("p1", "raft", Vector3(5000001.0, 0.0, 0.0), 0.0)
	assert_false(vid == "", "a raft is placed 5,000,001 m out")
	_players["p1"] = WorldPos.from_world(5000001.0, 0.0, 0.0)
	assert_eq(v.board("p1", vid), "", "the owner boards there")
	assert_true(v.is_afloat("p1"), "the water is under the exact record")
	_drop(v)

func _test_vehicle_turn_rate() -> void:
	var v := _rig()
	_players["p1"] = Vector3(10, 0, 0)
	_players["p2"] = Vector3(10, 0, 0)
	_clan_members = ["p1", "p2"]
	var vid: String = v.place("p1", "raft", Vector3(10, 0, 0), 0.0)
	assert_eq(v.board("p1", vid), "", "the owner takes the helm")
	assert_eq(v.board("p2", vid), "", "a passenger boards the second seat")
	# Run ahead along +X, then the driver doubles back to -X.
	_players["p1"] = Vector3(20, 0, 0)
	for i in 3:
		v.step(0.1)
	_players["p1"] = Vector3(5, 0, 0)
	var h_before := float(v.get_vehicle(vid)["heading"])
	var aft_before := _seat(v, "p2")
	v.step(0.1)
	var h_after := float(v.get_vehicle(vid)["heading"])
	var aft_after := _seat(v, "p2")
	assert_true(absf(angle_difference(h_before, h_after)) <= VehicleSlice.TURN_RATE * 0.1 + 1e-5, "the hull turns no faster than the turn rate (%f rad)" % absf(angle_difference(h_before, h_after)))
	assert_true((aft_after - aft_before).length() < 1.0, "the aft seat moves less than a metre (%f m)" % (aft_after - aft_before).length())
	assert_true(v.accepted_speed("p2") > v.accepted_speed("p1"), "the aft seat is allowed a little more speed for the turn")
	assert_eq(v.accepted_speed("p3"), 0.0, "a player not aboard is allowed no boat speed")
	_drop(v)

func _test_vehicle_downed_place_pick() -> void:
	var v := _rig()
	var down := { }
	v.rider_downed = func(pid: String) -> bool: return down.has(pid)
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("Raft", 1)
	v.inventory_of = func(pid: String) -> Variant: return inv if pid == "p1" else null
	_players["p1"] = Vector3(2, 0, 0)
	down["p1"] = true
	_resolved = []
	assert_eq(v.place_from("p1", "Raft", Vector3(1, 0, 0), 0.0), "downed", "a downed owner places nothing")
	assert_eq(inv.get_item_count("Raft"), 1, "and the raft stays in the pack")
	down.erase("p1")
	assert_eq(v.place_from("p1", "Raft", Vector3(1, 0, 0), 0.0), "", "back up, the owner places the raft")
	assert_eq(inv.get_item_count("Raft"), 0, "placing paid the item")
	var vid: String = v.all_vehicles()[0]
	down["p1"] = true
	assert_eq(v.pick_up("p1", vid), "downed", "a downed owner cannot pick the raft up")
	assert_true("downed" in VehicleSlice.SILENT, "and the refusal is silent")
	inv.free()
	_drop(v)


func _test_vehicle_input_preselected() -> void:
	var c := VehicleInput.new()
	c.selected_item = func() -> String: return "Raft"
	add_child(c)
	assert_eq(c.item, "Raft", "a raft selected before attach arms the click")
	c.free()
	var s := VehicleInput.new()
	s.selected_item = func() -> String: return "StoneAxe"
	add_child(s)
	assert_eq(s.item, "", "a non-vehicle selection leaves the click disarmed")
	s.free()
