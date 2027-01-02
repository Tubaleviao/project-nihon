extends "res://src/tests/test_support.gd"
## Phase 343 — bows: the arrow's path and what it meets, the host's refusals and costs, the damage and the Archery XP.

const RangedSlice := preload("res://src/battle/ranged_slice.gd")
const Rules := preload("res://src/battle/projectile_rules.gd")
const CombatXp := preload("res://src/battle/combat_xp.gd")
const ArrowViews := preload("res://src/battle/arrow_views.gd")
const BowInput := preload("res://src/battle/bow_input.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const I18n := preload("res://src/core/i18n.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const SoundEvents := preload("res://src/audio/sound_events.gd")

const RangedWiring := preload("res://src/battle/ranged_wiring.gd")
const PacketCodec := preload("res://src/networking/packet_codec.gd")

const BOW := "AethermiteBow"

func register() -> void:
	_run_test("ranged: an arrow is where the arithmetic says; a capsule, the ground and its range end it", _test_rules)
	_run_test("ranged: spread narrows with Archery and widens with wind above the threshold", _test_spread)
	_run_test("ranged: no bow, a broken bow, no arrow, an early release and a flood are refused and cost nothing", _test_refusals)
	_run_test("ranged: a shot costs one arrow and one point of wear, leaves from the host's position, and the arrows in the air are capped", _test_shot)
	_run_test("ranged: a hit deals the bow's damage; the ground and the range stop an arrow with none", _test_hit)
	_run_test("ranged: an arrow hit takes a creature's health through the battle slice", _test_apply_shot)
	_run_test("ranged: a shooter who leaves takes their arrows along, and a hit counts a target's effects once", _test_leave_and_land)
	_run_test("ranged: arrow hits grow Archery up to the per-target cap, the kill once", _test_xp)
	_run_test("ranged: the arrow, its recipe, its placeholders, its sounds and its keys exist", _test_assets)
	_run_test("ranged: an announced arrow and a bow intent survive the wire as JSON", _test_wire)
	_run_test("ranged: a view flies an announced arrow and drops it at its range; a hostile announcement is ignored", _test_views)

func _test_rules() -> void:
	var at := Rules.position_at(Vector3(1, 2, 3), Vector3(10, 4, 0), 9.8, 2.0)
	assert_true(at.distance_to(Vector3(21, 2 + 8 - 19.6, 3)) < 1e-4, "p = o + v t - g t^2 / 2")
	var body := { "id": "c1", "feet": Vector3(5, 0, 0), "radius": 0.5, "height": 1.5 }
	var through := Rules.capsule_hit(Vector3(0, 1, 0), Vector3(10, 1, 0), body["feet"], 0.5, 1.5)
	assert_true(absf(through - 0.45) < 0.01, "a segment through a capsule enters it at its near face")
	assert_eq(Rules.capsule_hit(Vector3(0, 3, 0), Vector3(10, 3, 0), body["feet"], 0.5, 1.5), -1.0, "over its head")
	assert_eq(Rules.capsule_hit(Vector3(0, 1, 2), Vector3(10, 1, 2), body["feet"], 0.5, 1.5), -1.0, "beside it")
	var wall := func(p: Vector3) -> bool: return p.x >= 3.0
	var met := Rules.first_hit(Vector3(0, 1, 0), Vector3(10, 1, 0), [body], wall)
	assert_eq(met["kind"], "ground", "ground before the creature stops the arrow")
	assert_true(absf(float(met["at"]) - 0.3) < 0.05, "at the ground")
	var behind := func(p: Vector3) -> bool: return p.x >= 8.0
	assert_eq(Rules.first_hit(Vector3(0, 1, 0), Vector3(10, 1, 0), [body], behind)["id"], "c1", "a creature before the ground")
	assert_eq(Rules.first_hit(Vector3(0, 1, 0), Vector3(2, 1, 0), [body], Callable())["kind"], "", "a clear step")

func _test_spread() -> void:
	var aim: Dictionary = RangedSlice.rules()["aim"]
	var base := Rules.spread_degrees(aim, false, 0.0)
	assert_true(Rules.spread_degrees(aim, true, 0.0) < base, "an apprentice groups tighter")
	assert_eq(Rules.spread_degrees(aim, false, float(aim["windThresholdKmh"])), base, "a breeze changes nothing")
	assert_true(Rules.spread_degrees(aim, false, float(aim["windThresholdKmh"]) + 20.0) > base, "a gale does")
	var turned := Rules.spread(Vector3.FORWARD, 2.0, 1.0, 0.37)
	assert_true(absf(rad_to_deg(turned.angle_to(Vector3.FORWARD)) - 2.0) < 0.01, "within the cone")

## A slice whose shooter "p1" holds a bow and `arrows` arrows; the clock is `now`.
func _rig(arrows: int = 5) -> Dictionary:
	var pack := InventorySlice.new()
	add_child(pack)
	pack.add_item(BOW, 1)
	if arrows > 0:
		pack.add_item("Arrow", arrows)
	var state := { "now": 100.0, "held": BOW, "origin": { "chunk": Vector2i(3, 4), "local": Vector3(1, 10, 1) },
		"bodies": [], "hits": [], "solid": false }
	var slice: Node = RangedSlice.new()
	slice.shooter_fn = func(_p: String) -> Dictionary: return state["origin"]
	slice.pack_fn = func(_p: String) -> Object: return pack
	slice.held_fn = func(_p: String) -> String: return state["held"]
	slice.bodies_fn = func(_o: Dictionary, _r: float) -> Array: return state["bodies"]
	slice.solid_fn = func(_o: Dictionary, _at: Vector3) -> bool: return state["solid"]
	slice.hit_fn = func(p: String, id: String, damage: float, outcome: String) -> void: state["hits"].append([p, id, damage, outcome])
	slice.tier_fn = func(_p: String) -> String: return "novice"
	slice.wind_fn = func(_o: Dictionary) -> float: return 0.0
	slice.now_fn = func() -> float: return state["now"]
	return { "s": slice, "pack": pack, "st": state }

func _free_rig(rig: Dictionary) -> void:
	rig["s"].free()
	rig["pack"].free()

## Draw, wait out the draw, loose along `dir`.
func _shoot(rig: Dictionary, dir: Vector3 = Vector3(1, 0, 0)) -> String:
	var why: String = rig["s"].intent("p1", "draw", Vector3.ZERO)
	if why != "":
		return why
	rig["st"]["now"] += 1.0
	return rig["s"].intent("p1", "fire", dir)

func _test_refusals() -> void:
	var rig := _rig()
	var s: Node = rig["s"]
	rig["st"]["held"] = "StoneKnife"
	assert_eq(_shoot(rig), "no_bow", "no bow in hand")
	rig["st"]["held"] = BOW
	assert_eq(s.intent("p1", "fire", Vector3.RIGHT), "not_drawn", "loosed without drawing")
	s.intent("p1", "draw", Vector3.ZERO)
	assert_eq(s.intent("p1", "draw", Vector3.ZERO), "too_soon", "a flood of draws is dropped")
	rig["st"]["now"] += 0.2
	assert_eq(s.intent("p1", "fire", Vector3.RIGHT), "not_drawn", "before the draw time")
	rig["st"]["origin"] = {}
	assert_eq(_shoot(rig), "cannot", "down or held")
	rig["st"]["origin"] = { "chunk": Vector2i.ZERO, "local": Vector3.ZERO }
	assert_eq(_shoot(rig, Vector3.ZERO), "bad_aim", "no direction")
	assert_eq(_shoot(rig, Vector3(INF, 0, 0)), "bad_aim", "no finite direction")
	assert_eq(rig["pack"].get_item_count("Arrow"), 5, "no refusal costs an arrow")
	assert_eq(_shoot(rig), "", "a good shot")
	s.intent("p1", "draw", Vector3.ZERO)
	rig["st"]["now"] += 1.0
	assert_eq(s.intent("p1", "fire", Vector3.RIGHT), "", "and the next")
	s._draws["p1"] = { "at": rig["st"]["now"] - 1.0, "item": BOW }
	assert_eq(s.intent("p1", "fire", Vector3.RIGHT), "too_soon", "over the rate")
	assert_eq(rig["pack"].get_item_count("Arrow"), 3, "two shots, two arrows")
	while rig["pack"].get_item_count("Arrow") > 0:
		rig["pack"].consume_items({ "Arrow": 1 })
	assert_eq(_shoot(rig), "no_arrow", "an empty quiver")
	rig["pack"].add_item("Arrow", 1)
	while rig["pack"].use_item(BOW, "use"):
		pass
	assert_eq(_shoot(rig), "broken_bow", "a worn-out bow")
	assert_eq(rig["pack"].get_item_count("Arrow"), 1, "which costs no arrow")
	_free_rig(rig)

func _test_shot() -> void:
	var rig := _rig(20)
	var s: Node = rig["s"]
	var sent: Array = []
	var cb := func(data: Dictionary) -> void: sent.append(data)
	GameBus.projectile_spawned.connect(cb)
	var wear: float = rig["pack"].get_durability(BOW)
	assert_eq(_shoot(rig), "", "shot")
	GameBus.projectile_spawned.disconnect(cb)
	assert_eq(rig["pack"].get_item_count("Arrow"), 19, "one arrow")
	assert_true(rig["pack"].get_durability(BOW) < wear, "and the bow wore")
	assert_eq(sent.size(), 1, "announced once")
	assert_eq(sent[0]["origin"]["chunk"], Vector2i(3, 4), "from where the host holds the shooter")
	assert_true((sent[0]["origin"]["local"] as Vector3).is_equal_approx(Vector3(1, 10 + RangedSlice.EYE_HEIGHT_M, 1)), "at eye height")
	var speed := float(RangedSlice.bow_row(BOW)["speedMps"])
	assert_true(absf((sent[0]["velocity"] as Vector3).length() - speed) < 0.01, "at the bow's speed, whatever the client sent")
	var cap := int(RangedSlice.rules()["maxLivePerShooter"])
	for i in cap - 1:
		assert_eq(_shoot(rig), "", "under the cap")
	assert_eq(_shoot(rig), "too_many", "one shooter's arrows are capped")
	assert_eq(s.in_flight(), cap, "bounded")
	_free_rig(rig)

func _test_hit() -> void:
	var rig := _rig()
	var s: Node = rig["s"]
	var row := RangedSlice.bow_row(BOW)
	rig["st"]["bodies"] = [{ "id": "boar", "feet": Vector3(8, -1.4, 0), "radius": 0.8, "height": 2.0 }]
	assert_eq(_shoot(rig), "", "shot at a boar")
	for i in 40:
		s.tick(0.05)
	var hits: Array = rig["st"]["hits"]
	assert_eq(hits.size(), 1, "it met the boar once")
	assert_eq(s.in_flight(), 0, "and stopped there")
	if hits.size() == 1:
		var base := float(EquipmentRules.player_hit(BOW)["total"]) * float(row["damageMultiplier"])
		var factor: float = 2.0 if hits[0][3] == "critical" else 1.0
		assert_true(hits[0][2] >= base * 0.85 * factor - 0.001 and hits[0][2] <= base * 1.15 * factor + 0.001, "with the bow's damage")
	rig["st"]["solid"] = true
	assert_eq(_shoot(rig), "", "shot into the ground")
	s.tick(0.1)
	assert_eq(s.in_flight(), 0, "the ground stops it")
	rig["st"]["solid"] = false
	rig["st"]["bodies"] = []
	var ended: Array = []
	var cb := func(data: Dictionary) -> void: ended.append(data)
	GameBus.projectile_ended.connect(cb)
	assert_eq(_shoot(rig), "", "shot at nothing")
	for i in 100:
		s.tick(0.05)
	GameBus.projectile_ended.disconnect(cb)
	assert_eq(s.in_flight(), 0, "past its range it ends")
	assert_eq(hits.size(), 1, "and hit nothing")
	assert_true(ended.size() == 1 and (ended[0]["at"] as Vector3).length() <= float(row["rangeM"]) + 0.5, "within the range")
	_free_rig(rig)

func _test_apply_shot() -> void:
	var battle: Node = BattleSlice.new()
	add_child(battle)
	var died: Array = []
	var cb := func(id: String, _pos: Vector3, killer: String, _landing: Vector3) -> void: died.append([id, killer])
	GameBus.creature_died.connect(cb)
	var first: Dictionary = battle.apply_shot("player", "ForestBoar", 10.0, "hit")
	var max_hp: float = battle.base_hp_of("ForestBoar")
	assert_true(absf(float(first["defender_hp_remaining"]) - (max_hp - 10.0)) < 0.01, "the creature lost that much")
	assert_false(battle.resolving_shot, "the flag is put down again")
	assert_eq(battle.apply_shot("player", "ForestBoar", max_hp, "hit")["outcome"], "kill", "and dies of enough")
	GameBus.creature_died.disconnect(cb)
	assert_eq(died, [["ForestBoar", "player"]], "announced with the shooter")
	battle.free()

func _test_leave_and_land() -> void:
	var rig := _rig()
	var s: Node = rig["s"]
	rig["st"]["bodies"] = [{ "id": "boar", "feet": Vector3(8, -1.4, 0), "radius": 0.8, "height": 2.0 }]
	assert_eq(_shoot(rig), "", "an arrow in the air")
	s.intent("p1", "draw", Vector3.ZERO)
	var ended: Array = []
	var cb := func(data: Dictionary) -> void: ended.append(data)
	GameBus.projectile_ended.connect(cb)
	s.forget("someone_else")
	assert_eq(s.in_flight(), 1, "another player's leaving changes nothing")
	s.forget("p1")
	GameBus.projectile_ended.disconnect(cb)
	assert_eq(s.in_flight(), 0, "the arrow goes with its shooter")
	assert_true(ended.size() == 1 and str(ended[0]["hit"]) == "", "its end is announced, as no hit")
	assert_false(s.is_drawing("p1"), "and so does the draw")
	for i in 40:
		s.tick(0.05)
	assert_eq(rig["st"]["hits"], [], "nothing lands, so no record is made for a player who left")
	_free_rig(rig)
	var script := GDScript.new()
	script.source_code = (RangedWiring as GDScript).source_code.get_slice("# --- the local player's hands", 0).replace("extends \"res://src/core/wiring.gd\"", "extends RefCounted\nvar root: Object\nconst GameRoot := preload(\"res://src/core/game_root.gd\")\nvar wired: Array = []\nfunc connect_bus(s: Signal, _c: Callable) -> void:\n\twired.append(s.get_name())").replace("super.unwire()", "pass")
	assert_eq(script.reload(), OK, "the wiring on a stub root")
	var stub := GDScript.new()
	stub.source_code = """extends RefCounted
var _battle: Object = self
var _creature: Object = self
var _registry: Object = self
var _combat_wiring: Object = self
var _status: Object = self
var combat_xp: Object = self
var _terrain: Object = null
var local_player_id := "host"
var dealt: Array = []
func get_instance_state(_id: String) -> String: return "idle"
func get_instance_position(_id: String) -> Vector3: return Vector3.ZERO
func base_hp_of(_id: String) -> float: return 60.0
func status_now() -> float: return 0.0
func damage_factor(_id: String, _now: float) -> float: return 2.0
func apply_shot(who: String, _id: String, damage: float, outcome: String) -> Dictionary:
	dealt.append([who, damage])
	return { "outcome": outcome }
func on_arrow_hit(_r: Object, _p: String, _i: String, _o: String, _row: Dictionary, _hp: float, _n: bool) -> int: return 0
"""
	stub.reload()
	var w: RefCounted = script.new()
	w.root = stub.new()
	w.land("p1", "boar", 10.0, "hit")
	assert_eq(w.root.dealt, [["p1", 10.0]], "the battle slice alone applies the target's status effects")
	w._connect_all()
	assert_true(w.wired.has(&"player_left"), "the wiring hears a player leave")
	w.root = null

func _test_xp() -> void:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	var xp := CombatXp.new()
	var row: Dictionary = RangedSlice.rules()["xp"]
	var total := 0
	for i in int(row["maxHitsPerTarget"]) + 3:
		total += xp.on_arrow_hit(reg, "p1", "boar1", "hit", row, 60.0, false)
	assert_eq(total, int(row["hit"]) * int(row["maxHitsPerTarget"]), "the cap")
	assert_eq(xp.on_arrow_hit(reg, "p1", "boar1", "kill", row, 60.0, false), int(row["kill"]), "the kill still pays, once")
	assert_eq(reg.get_skill_xp("p1", "Archery"), total + int(row["kill"]), "all of it Archery")
	assert_eq(xp.on_arrow_hit(reg, "p1", "boar2", "miss", row, 60.0, false), 0, "a miss teaches nothing")
	assert_true(WorkSkills.granted_skills().has("Archery"), "Archery has a source")
	assert_false(WorkSkills.without_source().has("Archery"), "and left the list of those without")
	reg.free()

func _test_assets() -> void:
	assert_true(GameData.ITEMS.has("Arrow"), "the item")
	assert_true(GameData.RECIPES.has("RecipeArrow"), "its recipe")
	assert_true(AssetOverlay.has_key("meshes", AssetOverlay.item_model_key("Arrow")), "a placeholder arrow mesh")
	assert_true(FileAccess.file_exists("res://assets/icons/items/Arrow.png.raw"), "and icon")
	for event: String in ["combat.bow_fire", "combat.arrow_hit"]:
		assert_false(SoundEvents.event(event).is_empty(), "the sound %s" % event)
	var rows := InputLabels.controls_rows().filter(func(r: Dictionary) -> bool: return r["action"] == "bow")
	assert_eq(rows.size(), 1, "the controls list the bow")
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for key in ["ranged.refused.no_bow", "ranged.refused.broken_bow", "ranged.refused.no_arrow", "ranged.refused.not_drawn",
			"ranged.refused.too_many", "ranged.refused.cannot", "ranged.refused.bad_aim", "controls.row22"]:
		for locale in ["en", "pt_BR"]:
			assert_true(str((cats[locale] as Dictionary).get(key, "")) != "", "%s has a %s string" % [key, locale])

func _test_wire() -> void:
	var origin := { "chunk": Vector2i(-7, 12), "local": Vector3(3.5, 10.0, 1.25) }
	var sent := { "id": 4, "by": "p:1", "origin": origin, "velocity": Vector3(10, 2, -3), "gravity": 9.8, "range": 70.0 }
	var bytes := PacketCodec.encode({ "type": "own_state_synced", "data": { "projectile": { "k": "spawn",
		"data": RangedWiring.to_wire(sent) } } })
	var got: Dictionary = RangedWiring.from_wire(PacketCodec.decode(bytes)["data"]["projectile"]["data"])
	assert_eq(got.get("origin"), origin, "the exact origin")
	assert_eq(got.get("velocity"), Vector3(10, 2, -3), "the velocity")
	assert_false(RangedWiring.from_wire({ "origin": "x", "velocity": "(1, 0, 0)", "at": [1, "a", 2] }).has("velocity"), "text is no vector")
	var heard: Array = []
	var cb := func(action: String, dir: Vector3, who: String) -> void: heard.append([action, dir, who])
	var net: Node = NetworkingSlice.new()
	add_child(net)
	net._player_ids[5] = "p_shooter"
	GameBus.bow_intent.connect(cb)
	var packet := PacketCodec.decode(PacketCodec.encode({ "type": "bow_intent", "a": "fire", "d": [0.0, 0.0, -1.0], "o": [9, 9, 9] }))
	net._route_c2h(5, packet)
	GameBus.bow_intent.disconnect(cb)
	assert_eq(heard, [["fire", Vector3(0, 0, -1), "p_shooter"]], "the direction arrives; the shooter is the connection's")
	net.free()

func _test_views() -> void:
	var views: Node = ArrowViews.new()
	add_child(views)
	views.spawn({ "id": 1, "origin": "nowhere", "velocity": Vector3.RIGHT })
	views.spawn({ "id": 2, "origin": { "chunk": Vector2i.ZERO, "local": Vector3.ZERO }, "velocity": Vector3(INF, 0, 0) })
	assert_eq(views.count(), 0, "a hostile announcement draws nothing")
	views.spawn({ "id": 3, "origin": { "chunk": Vector2i.ZERO, "local": Vector3.ZERO }, "velocity": Vector3(10, 0, 0),
		"gravity": 9.8, "range": 5.0 })
	assert_eq(views.count(), 1, "one arrow")
	views.step(0.2)
	assert_eq(views.count(), 1, "in the air")
	views.step(1.0)
	assert_eq(views.count(), 0, "gone past its range")
	var input: Node = BowInput.new()
	assert_false(input.drawing(), "no draw until a click")
	input.free()
	views.free()
