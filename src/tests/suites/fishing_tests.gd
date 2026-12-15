extends "res://src/tests/test_support.gd"
## Phase 322 — fishing: a cast with a rod at water in reach lands a fish of that water kind and grows Fishing; a cast
## without a rod, at dry ground, out of reach or over the rate limit lands nothing and the asking peer gets a reason;
## a higher Fishing tier raises the expected catch.

const FishingRules := preload("res://src/world/fishing_rules.gd")
const FishingSlice := preload("res://src/world/fishing_slice.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("fishing: the catch tables name fish of their water kind", _test_tables)
	_run_test("fishing: a cast with a rod at water in reach lands a fish of that kind and grows Fishing", _test_cast_lands)
	_run_test("fishing: a cast without a rod, at dry ground, out of reach or over the rate limit lands nothing", _test_refusals)
	_run_test("fishing: a refusal reaches the asking peer with a reason that has a catalog key in both locales", _test_reasons)
	_run_test("fishing: moving away or dropping the rod cancels a cast", _test_cancel)
	_run_test("fishing: Fishing's yield bonus raises the expected catch at a higher tier", _test_yield_bonus)
	_run_test("fishing: local intent, reach slack, flat cancel and rod wear", _test_review_fixes)
	_run_test("fishing: a blocked angler cannot cast, a full pack costs no rod wear", _test_blocked_and_full)
	_run_test("fishing: a 1 m wide water strip is detected and the bonus roll is independent of the quantity roll (#849)", _test_thin_water_and_bonus_roll)
	_run_test("fishing: the water kind comes from the width, the ground and the sea level", _test_kind_from)

## A host with one angler "p1" standing at the origin, holding `rod` ("" for empty hands); water is `kind` (or "")
## for every point with z < -2 (the shore is 2 m ahead).
func _rig(rod: String, kind: String) -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	var inv: Node = reg.get_inventory("p1")
	if rod != "":
		inv.add_item(rod, 1)
	var hand := _rig_hand(inv, rod)
	var s := FishingSlice.new()
	s.registry = reg
	s.position_of = func(_pid: String) -> Variant: return Vector3.ZERO
	s.water_kind_of = func(_x: float, z: float) -> String: return kind if z < -2.0 else ""
	var clock := { "t": 100.0 }
	s.mono_sec = func() -> float: return float(clock["t"])
	s.roll = func() -> float: return 0.0
	add_child(s)
	return { "reg": reg, "slice": s, "clock": clock, "hand": hand, "inv": inv }

func _free(rig: Dictionary) -> void:
	(rig["slice"] as Node).free()
	(rig["reg"] as Node).free()

func _test_tables() -> void:
	for kind: String in FishingRules.water_kinds():
		var w := FishingRules.water(kind)
		assert_true(not (w.get("catches", []) as Array).is_empty(), "%s water has catches" % kind)
		assert_true(FishingRules.wait_seconds(kind, 0.5) > 0.0, "%s water has a wait" % kind)
	assert_eq(FishingRules.catch_of("river", 1.0, 0.0, 0.0)["item"], "RiverTrout", "a river gives trout")
	assert_eq(FishingRules.catch_of("sea", 1.0, 0.0, 0.0)["item"], "SeaMackerel", "the sea gives mackerel")
	assert_eq(FishingRules.catch_of("swamp", 1.0, 0.0, 0.0), {}, "an unknown water gives nothing")
	assert_eq(FishingRules.rod_work(), "fish", "a cast needs the fish work")

func _test_cast_lands() -> void:
	for kind: String in ["river", "lake", "sea"]:
		var rig := _rig("WoodenRod", kind)
		var s: Node = rig["slice"]
		var inv: Node = rig["inv"]
		var xp0: int = rig["reg"].get_skill_xp("p1", "Fishing")
		assert_eq(s.cast("p1", 0.0, -5.0), "", "%s: a cast at water in reach starts" % kind)
		assert_true(s.casting("p1"), "%s: the line is in the water" % kind)
		s.tick(60.0)
		assert_false(s.casting("p1"), "%s: the wait is over" % kind)
		var table: Array = FishingRules.water(kind)["catches"]
		var landed := 0
		for c: Dictionary in table:
			landed += inv.get_item_count(str(c["item"]))
		assert_true(landed >= 1, "%s: a fish of that water is in the pack" % kind)
		assert_true(int(rig["reg"].get_skill_xp("p1", "Fishing")) > xp0, "%s: Fishing grew" % kind)
		_free(rig)

func _test_refusals() -> void:
	var rig := _rig("", "river")
	var s: Node = rig["slice"]
	assert_eq(s.cast("p1", 0.0, -5.0), "no_rod", "bare hands cannot cast")
	rig["clock"]["t"] += 5.0
	rig["inv"].add_item("WoodenRod", 1)
	rig["hand"]["item"] = "WoodenRod"
	assert_eq(s.cast("p1", 0.0, -1.0), "no_water", "dry ground gives no cast")
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", 0.0, -50.0), "far", "water out of reach gives no cast")
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", NAN, -5.0), "bad_args", "a non-finite offset is refused")
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", 0.0, -5.0), "", "a good cast starts")
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", 0.0, -5.0), "busy", "a second cast while the line is out is refused")
	assert_eq(s.cast("p1", 0.0, -5.0), "rate", "a cast right after another is rate-limited")
	assert_eq(rig["inv"].get_item_count("RiverTrout"), 0, "nothing was caught")
	_free(rig)

func _test_reasons() -> void:
	var rig := _rig("", "river")
	var seen: Array = []
	var on := func(pid: String, item: String, _qty: int, reason: String) -> void: seen.append([pid, item, reason])
	GameBus.fish_resolved.connect(on)
	GameBus.fish_intent.emit("cast", { "dx": 0.0, "dz": -5.0 }, "p1")
	GameBus.fish_resolved.disconnect(on)
	assert_eq(seen, [["p1", "", "no_rod"]], "the asking peer is told why through the bus")
	for r: String in FishingSlice.REASONS:
		if r == "rate":
			continue
		assert_true(I18n.has_key("fish.refused." + r), "fish.refused.%s has a catalog key" % r)
	for k: String in ["fish.cast", "fish.caught", "fish.lost"]:
		assert_true(I18n.has_key(k), "%s has a catalog key" % k)
	_free(rig)

func _test_cancel() -> void:
	var rig := _rig("WoodenRod", "lake")
	var s: Node = rig["slice"]
	assert_eq(s.cast("p1", 0.0, -5.0), "", "cast")
	rig["hand"]["item"] = ""
	s.tick(0.1)
	assert_false(s.casting("p1"), "dropping the rod cancels the cast")
	rig["clock"]["t"] += 5.0
	rig["hand"]["item"] = "WoodenRod"
	assert_eq(s.cast("p1", 0.0, -5.0), "", "cast again")
	s.position_of = func(_pid: String) -> Variant: return Vector3(10, 0, 0)
	s.tick(0.1)
	assert_false(s.casting("p1"), "walking away cancels the cast")
	assert_eq(rig["inv"].get_item_count("LakeCarp"), 0, "no catch")
	_free(rig)

func _test_review_fixes() -> void:
	var rig := _rig("WoodenRod", "lake")
	var s: Node = rig["slice"]
	var inv: Node = rig["inv"]
	var before := float(inv.get_active_durability("WoodenRod"))
	assert_eq(s.cast("p1", 0.0, -(FishingRules.reach() + 0.01)), "", "float noise past the reach is accepted")
	assert_eq(float(inv.get_active_durability("WoodenRod")), before, "a cast in flight has not worn the rod")
	s.position_of = func(_pid: String) -> Variant: return Vector3(0, 4, 0)
	s.tick(0.1)
	assert_true(s.casting("p1"), "a jump does not cancel the cast")
	rig["clock"]["t"] += 5.0
	s.cancel("p1", "moved")
	assert_eq(s.cast("p1", 0.0, -(FishingRules.reach() + 1.0)), "far", "well past the reach is refused")
	s.position_of = func(_pid: String) -> Variant: return Vector3(0, 0, 0)
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", 0.0, -5.0), "", "a cast starts")
	s.tick(1000.0)
	assert_true(float(inv.get_active_durability("WoodenRod")) < before, "a landed cast wears the rod")
	_free(rig)

func _test_blocked_and_full() -> void:
	var rig := _rig("WoodenRod", "lake")
	var s: Node = rig["slice"]
	var inv: Node = rig["inv"]
	var down := { "v": true }
	s.blocked_for = func(_pid: String) -> bool: return bool(down["v"])
	assert_eq(s.cast("p1", 0.0, -5.0), "blocked", "a downed, aboard or mounted angler cannot cast")
	down["v"] = false
	rig["clock"]["t"] += 5.0
	assert_eq(s.cast("p1", 0.0, -5.0), "", "a free angler casts")
	down["v"] = true
	s.tick(0.1)
	assert_false(s.casting("p1"), "boarding or going down cancels the cast")
	down["v"] = false
	rig["clock"]["t"] += 5.0
	# A full pack: the fish is lost, the rod keeps its point.
	var before := float(inv.get_active_durability("WoodenRod"))
	while inv.add_item("RiverTrout", 1):
		pass
	assert_eq(s.cast("p1", 0.0, -5.0), "", "cast with a full pack")
	s.tick(1000.0)
	assert_eq(float(inv.get_active_durability("WoodenRod")), before, "a catch that does not fit costs the rod nothing")
	# The cast map forgets idle anglers.
	rig["clock"]["t"] += 60.0
	s.tick(0.1)
	assert_true(s._last_cast.is_empty(), "idle anglers are forgotten")
	_free(rig)

func _test_yield_bonus() -> void:
	var skill := WorkSkills.bonus_skill("fish", "yield")
	assert_eq(skill, "Fishing", "Fishing owns the fish yield bonus")
	var novice := WorkSkills.bonus_factor(skill, "novice")
	var master := WorkSkills.bonus_factor(skill, "master")
	assert_true(master > novice, "a master angler's factor is higher")
	var rng := RandomNumberGenerator.new()
	rng.seed = 322
	var lo := 0
	var hi := 0
	for i in 400:
		var a := rng.randf()
		var b := rng.randf()
		var c := rng.randf()
		lo += int(FishingRules.catch_of("sea", novice, a, b, c)["qty"])
		hi += int(FishingRules.catch_of("sea", master, a, b, c)["qty"])
	assert_true(hi > lo, "the same rolls land more at master (%d vs %d)" % [hi, lo])

func _test_thin_water_and_bonus_roll() -> void:
	var rig := _rig("WoodenRod", "river")
	var s: Node = rig["slice"]
	s.water_kind_of = func(_x: float, z: float) -> String: return "river" if z < -3.1 and z > -3.9 else ""   # holds -3.5 but neither -3 nor -4
	assert_eq(s.cast("p1", 0.0, -5.0), "", "a 1 m strip between whole-metre samples is found")
	_free(rig)
	var factor := WorkSkills.bonus_factor(WorkSkills.bonus_skill("fish", "yield"), "master")
	var lo := int(FishingRules.catch_of("sea", factor, 0.0, 0.5, 0.0)["qty"])
	var hi := int(FishingRules.catch_of("sea", factor, 0.0, 0.5, 0.99)["qty"])
	assert_true(lo >= hi, "a low bonus roll never lands less than a high one")
	assert_eq(int(FishingRules.catch_of("sea", factor, 0.0, 0.5, 0.0)["qty"]), lo, "the same rolls give the same catch")
	# the bonus extra (qty minus the base) is set by the bonus roll alone, whatever the quantity roll (the old
	# fmod(yield_roll * 7.31, 1) shared one roll between the two)
	for b in [0.0, 0.3, 0.99]:
		for y in [0.1, 0.37, 0.8]:
			var base := int(FishingRules.catch_of("sea", 0.0, 0.0, y, b)["qty"])
			assert_eq(int(FishingRules.catch_of("sea", factor, 0.0, y, b)["qty"]), WorkSkills.yield_units(base, factor, b), "bonus %s, quantity roll %s: the bonus roll alone decides the extra" % [b, y])

func _test_kind_from() -> void:
	assert_eq(FishingRules.kind_from(INF, 10.0, 0.0), "lake", "infinite width is a lake")
	assert_eq(FishingRules.kind_from(8.0, 10.0, 0.0), "river", "a finite width is a river")
	assert_eq(FishingRules.kind_from(0.0, -5.0, 0.0), "sea", "dry of fresh water but below sea level is the sea")
	assert_eq(FishingRules.kind_from(0.0, 5.0, 0.0), "", "dry land is not water")
