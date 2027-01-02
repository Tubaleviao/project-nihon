extends "res://src/tests/test_support.gd"
## Phase 348 — creatures keep hours: the fabric curves, what a chunk spawns at noon and at midnight, and what happens to
## a creature whose hours end with and without a player to see it.

const ActivityRules := preload("res://src/creature/activity_rules.gd")

const CHUNK := Vector2i(400, 3)   # away from the newcomer ground

func register() -> void:
	_run_test("hours: each activity's multiplier at noon, dusk and midnight comes from the fabric curve", _test_curves)
	_run_test("hours: a nocturnal hunter notices players farther at night", _test_aggro)
	_run_test("hours: noon spawns the diurnal pack only, midnight the nocturnal one", _test_spawn_by_hour)
	_run_test("hours: a creature whose hours end with no player in range is despawned", _test_despawn_unseen)
	_run_test("hours: one in a player's view flees first and is despawned out of sight", _test_despawn_seen)
	_run_test("hours: a companion is never despawned by its hours", _test_tamed_stays)
	_run_test("hours: a chunk left streamed gets its pack back when the hours open", _test_reopen)
	_run_test("hours: a retiring creature runs from the player, and the host's word removes it on a client", _test_ai_and_client)

func _test_curves() -> void:
	var expected := {   # noon (60), dusk (0), midnight (-40)
		"always": [1.0, 1.0, 1.0], "diurnal": [1.0, 1.0, 0.0],
		"nocturnal": [0.0, 0.4, 1.0], "crepuscular": [0.5, 1.0, 0.25],
	}
	for activity in expected:
		var got := [ActivityRules.multiplier(activity, 60.0), ActivityRules.multiplier(activity, 0.0), ActivityRules.multiplier(activity, -40.0)]
		for i in 3:
			assert_true(absf(float(got[i]) - float(expected[activity][i])) < 0.001, "%s #%d" % [activity, i])
	for elev in [-90, -45, -6, 0, 3, 30, 90]:
		assert_eq(ActivityRules.multiplier("always", elev), 1.0, "always is 1 at %d" % elev)
	for id in GameData.CREATURES:
		assert_true(ActivityRules.activity_of(GameData.CREATURES[id]) in expected, "%s keeps a known activity" % id)

func _test_aggro() -> void:
	assert_true(ActivityRules.aggro_factor("nocturnal", 2, -30.0) > 1.0, "a night hunter at night")
	assert_eq(ActivityRules.aggro_factor("nocturnal", 2, 30.0), 1.0, "not by day")
	assert_eq(ActivityRules.aggro_factor("nocturnal", 0, -30.0), 1.0, "not a passive one")
	assert_eq(ActivityRules.aggro_factor("diurnal", 3, -30.0), 1.0, "not a day hunter")

## A creature resource with only what spawning reads.
class _Species extends Resource:
	var activity := "always"
	var aggressionLevel := 0
	var biome := 0
	var spawnCount := 2
	var spawnChance := 4.0   # above 1 even after the season factor
	var spawnDensity := 0.0

func _species(activity: String) -> Resource:
	var r := _Species.new()
	r.activity = activity
	return r

## A host rig: one biome, a diurnal and a nocturnal species, and a clock at `hour` on the equator.
func _rig(hour: float) -> Dictionary:
	var biome := _BiomeStub.new()
	biome.biome = "TemperateForest"
	add_child(biome)
	var c := CreatureSlice.new()
	c.render_visuals = false
	c.creature_table = { "SteppeBison": _species("diurnal"), "GraywolfPack": _species("nocturnal") }
	c.terrain_slice = biome
	var clock := WorldClock.new()
	clock.time_days = hour / 24.0
	c.world_clock = clock
	add_child(c)
	var players := {}
	c.player_positions = func() -> Dictionary: return players
	return { "c": c, "biome": biome, "clock": clock, "players": players }

func _count(c: Node, species: String) -> int:
	return c.get_all_instances().filter(func(i: Dictionary) -> bool: return i["creature_id"] == species and i["state"] != "dead").size()

func _free_rig(r: Dictionary) -> void:
	r["c"].free()
	r["biome"].free()

func _test_spawn_by_hour() -> void:
	var noon := _rig(12.0)
	noon["c"].spawn_for_chunk(CHUNK)
	assert_eq(_count(noon["c"], "GraywolfPack"), 0, "no nocturnal pack at noon")
	assert_eq(_count(noon["c"], "SteppeBison"), 2, "the diurnal pack at its full chance")
	_free_rig(noon)
	var night := _rig(0.0)
	night["c"].spawn_for_chunk(CHUNK)
	assert_eq(_count(night["c"], "SteppeBison"), 0, "no diurnal pack at midnight")
	assert_eq(_count(night["c"], "GraywolfPack"), 2, "the nocturnal pack at its full chance")
	_free_rig(night)

func _test_despawn_unseen() -> void:
	var r := _rig(12.0)
	var c: Node = r["c"]
	c.spawn_for_chunk(CHUNK)
	var gone: Array = []
	var seen := func(iid: String) -> void: gone.append(iid)
	GameBus.creature_retired.connect(seen)
	r["players"]["p1"] = Vector3(-5000, 0, -5000)
	r["clock"].time_days = 1.0   # midnight
	c.hours.sweep()
	GameBus.creature_retired.disconnect(seen)
	assert_eq(_count(c, "SteppeBison"), 0, "the day pack left")
	assert_eq(gone.size(), 2, "and peers are told")
	_free_rig(r)

func _test_despawn_seen() -> void:
	var r := _rig(12.0)
	var c: Node = r["c"]
	c.spawn_for_chunk(CHUNK)
	var at: Vector3 = c.get_all_instances()[0]["position"]
	r["players"]["p1"] = at + Vector3(10, 0, 0)
	r["clock"].time_days = 1.0
	c.hours.sweep()
	assert_eq(_count(c, "SteppeBison"), 2, "nothing pops away on screen")
	assert_true(c.instances_view().all(func(i: Dictionary) -> bool: return i["creature_id"] != "SteppeBison" or i.get("retiring", false)), "they head for cover")
	r["players"]["p1"] = at + Vector3(500, 0, 0)
	c.hours.sweep()
	assert_eq(_count(c, "SteppeBison"), 0, "gone once out of sight")
	_free_rig(r)

func _test_tamed_stays() -> void:
	var r := _rig(12.0)
	var c: Node = r["c"]
	c.spawn_for_chunk(CHUNK)
	var iid: String = c.get_all_instances().filter(func(i: Dictionary) -> bool: return i["creature_id"] == "SteppeBison")[0]["instance_id"]
	c.mark_tamed(iid, "p1")
	r["clock"].time_days = 1.0
	c.hours.sweep()
	assert_eq(_count(c, "SteppeBison"), 1, "only the companion is left")
	assert_eq(c.get_tamed_by(iid), "p1", "and it is the companion")
	_free_rig(r)

func _test_reopen() -> void:
	var r := _rig(12.0)
	var c: Node = r["c"]
	r["players"]["p1"] = Vector3(-5000, 0, -5000)
	c.spawn_for_chunk(CHUNK)
	r["clock"].time_days = 1.0
	c.hours.sweep()   # the night pack's hours open
	assert_eq(_count(c, "GraywolfPack"), 2, "the night pack arrives without a reload")
	r["clock"].time_days = 1.5
	c.hours.sweep()
	assert_eq(_count(c, "SteppeBison"), 2, "and the day pack is back at noon")
	assert_eq(_count(c, "GraywolfPack"), 0, "while the night pack has left")
	c.despawn_for_chunk(CHUNK)
	assert_true(c.hours.streamed.is_empty(), "an unloaded chunk is forgotten")
	_free_rig(r)

func _test_ai_and_client() -> void:
	var r := _rig(12.0)
	var c: Node = r["c"]
	c.spawn_for_chunk(CHUNK)
	var ai := CreatureAI.new()
	ai.creature_slice = c
	add_child(ai)
	var inst: Dictionary = c.instances_view()[0]
	var iid: String = inst["instance_id"]
	var player: Vector3 = (inst["position"] as Vector3) + Vector3(20, 0, 0)
	ai.player_targets = func() -> Dictionary: return { "player": player }
	inst["retiring"] = true
	var before: float = (inst["position"] as Vector3).distance_to(player)
	for i in 20:
		ai._tick_all(0.1)
	assert_eq(ai.get_state(iid), "fleeing", "a retiring creature flees even a distant player")
	assert_true((c.get_instance_position(iid) as Vector3).distance_to(player) > before, "away from them")
	ai.free()
	c.is_authoritative = false
	c.despawn_instance(iid)
	assert_true(not c.get_all_instances().any(func(i: Dictionary) -> bool: return i["instance_id"] == iid), "the host's word removes it")
	_free_rig(r)
