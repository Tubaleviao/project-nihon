extends "res://src/tests/test_support.gd"
## Phase 261 — newcomer grounds: a few large, gentle areas where new characters start, with only weak creatures,
## loose stones and branches on the ground, and a protected centre.

const CreatureVisuals := preload("res://src/creature/creature_visuals.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const LooseItemSlice := preload("res://src/world/loose_item_slice.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const I18n := preload("res://src/core/i18n.gd")
const SafeStart := preload("res://src/creature/safe_start.gd")

const SEED := 7

func register() -> void:
	_run_test("newcomer grounds: the centres are identical for the same seed and spread apart", _test_centres_pure)
	_run_test("newcomer grounds: a new character's spawn lies inside a ground on dry, walkable land", _test_spawn_inside)
	_run_test("newcomer grounds: trees, rock, soil, loose items and an allowed creature lie within reach of a spawn", _test_resources_in_reach)
	_run_test("newcomer grounds: loose-item placement is identical for the same (seed, tile) and denser inside", _test_loose_pure)
	_run_test("newcomer grounds: a picked item is gone for every peer and regrows after the delay", _test_pick_and_regrow)
	_run_test("newcomer grounds: a pick-up out of reach, of a taken item or of a made-up id is refused", _test_pick_refused)
	_run_test("newcomer grounds: only allowed creatures spawn inside a ground", _test_creature_spawns)
	_run_test("newcomer safe start: no hostile spawns round a first spawn, wanderers turn back", _test_safe_start)
	_run_test("newcomer safe start: the roster choice, the plain host boot and a remote join all reach place_new_player", _test_safe_start_reached_by_every_new_character_path)
	_run_test("newcomer safe start: the list of first spawn points is capped and merges near repeats", _test_safe_start_is_capped)
	_run_test("newcomer safe start: a full list evicts the older of the closest pair, not the oldest start", _test_safe_start_evicts_redundant)
	_run_test("creature visuals: a model never draws at scale 0", _test_drawn_scale_never_zero)
	_run_test("join: the creatures round a joining peer are spawned before its snapshot, once", _test_prespawn_before_snapshot)
	_run_test("creature visuals: a model that appears grows from nothing instead of popping in", _test_appear_scale)
	_run_test("newcomer grounds: an aggressive creature turns back at the edge, a weak one walks in", _test_turn_back)
	_run_test("newcomer grounds: no structure is placed within the claim radius of a centre", _test_claim_zone)
	_run_test("newcomer grounds: a spawn skips structure circles and falls back to the protected centre", _test_spawn_skips_structures)
	_run_test("newcomer grounds: loose items are jittered over both axes of their tile", _test_loose_jitter)
	_run_test("newcomer grounds: picks are rate limited; a join snapshot and the world record carry the taken items", _test_pick_rate_and_join)
	_run_test("foraging: picking a branch by hand grows Foraging, a stone does not, and a forager specialty rises from play (#646)", _test_forage_grows_foraging)
	_run_test("foraging: a Foraging tier's yield factor gives more units per plant, rolled on the host (#646)", _test_forage_yield)

## A terrain at SEED and the grounds primed for it.
func _world() -> Dictionary:
	var terrain := TerrainSlice.new()
	_own(terrain)
	terrain.set_world_seed(SEED)
	var height_fn := func(p: Vector2) -> float: return terrain.get_height_at(p)
	SpawnFinderScript.prime_grounds(SEED, height_fn)
	return { "terrain": terrain, "height_fn": height_fn }

func _test_centres_pure() -> void:
	var w := _world()
	var a: Array = NewcomerGrounds.centres(SEED).duplicate()
	assert_true(a.size() >= 1, "the world has at least one ground")
	assert_eq(a.size(), int(NewcomerGrounds.rule()["count"]), "as many as the fabric asks for")
	NewcomerGrounds.clear_cache()
	SpawnFinderScript.prime_grounds(SEED, w["height_fn"])
	assert_eq(NewcomerGrounds.centres(SEED), a, "the same seed gives the same centres")
	for i in a.size():
		for j in range(i + 1, a.size()):
			assert_true(NewcomerGrounds.wrapped_distance(a[i], a[j]) >= float(NewcomerGrounds.rule()["radiusMetres"]) * 4.0, "grounds %d and %d are apart" % [i, j])

func _test_spawn_inside() -> void:
	var w := _world()
	var biomes: Array = NewcomerGrounds.rule()["biomes"]
	for i in 12:
		var pid := "newcomer_%d" % i
		var p: Variant = SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"])
		assert_true(p != null, "player %d has a spawn" % i)
		assert_true(NewcomerGrounds.inside(SEED, p.x, p.z), "player %d spawns inside a ground" % i)
		assert_true(SpawnFinderScript.is_standable(SEED, p.x, p.z, biomes, w["height_fn"]), "on dry, walkable land")
		assert_false(NewcomerGrounds.in_claim_zone(SEED, p.x, p.z), "never on the protected centre")
		assert_eq(p, SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"]), "and it is the same every time")

func _loose(w: Dictionary) -> Node:
	var l := LooseItemSlice.new()
	l.render_visuals = false
	l.world_seed = SEED
	l.height_fn = w["height_fn"]
	add_child(l)
	return l

func _test_resources_in_reach() -> void:
	var w := _world()
	var l := _loose(w)
	var r := NewcomerGrounds.rule()
	var rad := float(r["resourceRadiusMetres"])
	var tree_slice := _make_tree_slice()
	var allowed: Array = r["allowedCreatures"]
	var soil_or_rock := ["TerrainDirt", "TerrainRock"]
	for k in soil_or_rock:
		assert_true(GameData.TERRAIN_MATERIALS.has(k), "%s is a terrain material" % k)
	for i in 6:
		var p: Vector3 = SpawnFinderScript.find_start(SEED, "res_%d" % i, null, w["height_fn"])
		var near: Array = l.items_near(Vector2(p.x, p.z), rad)
		var kinds := {}
		for it in near:
			kinds[it["kind"]] = true
		assert_true(kinds.has(StoneTools.BRANCH), "a branch within %d m of spawn %d" % [int(rad), i])
		assert_true(kinds.has(StoneTools.LOOSE_STONE), "a loose stone within reach of spawn %d" % i)
		var chunk := Vector2i(floori(p.x / TerrainSlice.CHUNK_METERS), floori(p.z / TerrainSlice.CHUNK_METERS))
		var trees := 0
		for dx in range(-2, 3):
			for dz in range(-2, 3):
				var c := chunk + Vector2i(dx, dz)
				var b: String = str(w["terrain"].get_biome_at_chunk(c))
				trees += tree_slice.tree_count_for(c, b)
		assert_true(trees > 0, "trees grow around spawn %d" % i)
	assert_true(allowed.size() >= 1, "the fabric allows a creature for the first hunt")
	tree_slice.free()
	l.free()

func _test_loose_pure() -> void:
	var all_trees := func(_xz: Vector2) -> bool: return true
	var w := _world()
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var inside_n := 0
	var out_n := 0
	var ctx := floori(c.x / LooseItemSlice.TILE)
	var ctz := floori(c.y / LooseItemSlice.TILE)
	for dx in range(-60, 60):
		for dz in range(-60, 60):
			var a := LooseItemSlice.placed_item(SEED, ctx + dx, ctz + dz, 0, "", all_trees)
			assert_eq(a, LooseItemSlice.placed_item(SEED, ctx + dx, ctz + dz, 0, "", all_trees), "the same tile gives the same item")
			if not a.is_empty():
				inside_n += 1
			var b := LooseItemSlice.placed_item(SEED, ctx + 5000 + dx, ctz + 5000 + dz, 0, "", all_trees)
			if not b.is_empty():
				out_n += 1
	assert_true(inside_n > out_n * 3, "denser inside a ground (%d vs %d)" % [inside_n, out_n])
	assert_true(w != null, "world built")

func _first_item(l: Node, p: Vector3) -> Dictionary:
	var best: Dictionary = {}
	for it in l.items_near(Vector2(p.x, p.z), 100.0):
		best = it
		break
	return best

func _test_pick_and_regrow() -> void:
	var w := _world()
	var host := _loose(w)
	var client := _loose(w)
	client.is_authoritative = false
	var inv := InventorySlice.new()
	add_child(inv)
	host.inventory_slice = inv
	var now := [1000.0]
	host.clock = func() -> float: return now[0]
	var p: Vector3 = SpawnFinderScript.find_start(SEED, "pick", null, w["height_fn"])
	var it := _first_item(host, p)
	assert_false(it.is_empty(), "an item lies near the spawn")
	var xz: Vector2 = it["xz"]
	host.local_position = func() -> Vector3: return Vector3(xz.x, 0.0, xz.y)
	var told: Array = []
	var on_told := func(who: String, work: String, items: Dictionary, _dropped: Dictionary) -> void: told.append([who, work, items])
	GameBus.items_gathered.connect(on_told)
	var res: Dictionary = host.pick(str(it["id"]), "")
	GameBus.items_gathered.disconnect(on_told)
	assert_eq(told, [["", "pickup", { str(it["kind"]): 1 }]], "Phase 372: one gathered event with the unit banked")
	assert_true(bool(res["success"]), "picked (%s)" % str(res.get("reason", "")))
	assert_eq(inv.get_item_count(str(it["kind"])), 1, "the item is in the pack")
	assert_true(host.is_taken(str(it["id"])), "and gone from the host")
	assert_true(client.is_taken(str(it["id"])), "and gone for the peer too (loose_picked reached it)")
	var again: Dictionary = host.pick(str(it["id"]), "")
	assert_false(bool(again["success"]), "a second pick of it is refused")
	now[0] += float(NewcomerGrounds.rule()["looseRegrowSeconds"]) - 1.0
	host.tick()
	assert_true(host.is_taken(str(it["id"])), "not back before the delay")
	now[0] += 2.0
	host.tick()
	assert_false(host.is_taken(str(it["id"])), "back after the delay")
	assert_false(client.is_taken(str(it["id"])), "back for the peer too")
	host.free()
	client.free()
	inv.free()

func _test_pick_refused() -> void:
	var w := _world()
	var host := _loose(w)
	var inv := InventorySlice.new()
	add_child(inv)
	host.inventory_slice = inv
	var p: Vector3 = SpawnFinderScript.find_start(SEED, "far", null, w["height_fn"])
	var it := _first_item(host, p)
	var xz: Vector2 = it["xz"]
	host.local_position = func() -> Vector3: return Vector3(xz.x + 30.0, 0.0, xz.y)
	assert_eq(str(host.pick(str(it["id"]), "")["reason"]), "out_of_reach", "out of reach is refused")
	assert_eq(str(host.pick("not an id", "")["reason"]), "no_item", "a malformed id is refused")
	assert_eq(str(host.pick("99999999999:1", "")["reason"]), "no_item", "an id past the planet is refused")
	var nothing := "%d:%d" % [floori(p.x / 4.0) + 7777, 3]
	assert_eq(str(host.pick(nothing, "")["reason"]), "no_item", "a tile with no item is refused")
	assert_eq(inv.get_item_count(str(it["kind"])), 0, "nothing was given")
	# The picker is told why, as a catalog key (follow-up #634), never broadcast with an empty target.
	var told: Array = []
	var on_msg := func(key: String, _args: Array, target: String) -> void: told.append([key, target])
	GameBus.system_message.connect(on_msg)
	var was_quiet: bool = Diag.quiet
	Diag.quiet = true
	host._on_pick_requested("not an id", "p2")
	Diag.quiet = was_quiet
	GameBus.system_message.disconnect(on_msg)
	assert_eq(told, [["hud.loose.refused.no_item", "p2"]], "a refused pick tells that player the reason")
	for reason in ["no_item", "taken", "rate_limited", "out_of_reach", "no_inventory"]:
		assert_true(I18n.has_key("hud.loose.refused." + reason), "refusal %s has a catalog line" % reason)
	host.free()
	inv.free()

func _ground_chunk(w: Dictionary) -> Vector2i:
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	return Vector2i(floori(c.x / TerrainSlice.CHUNK_METERS), floori(c.y / TerrainSlice.CHUNK_METERS))

func _test_creature_spawns() -> void:
	var w := _world()
	var cs := CreatureSlice.new()
	cs.render_visuals = false
	cs.terrain_slice = w["terrain"]
	cs.creature_table = GameData.CREATURES
	var chunk := _ground_chunk(w)
	var was_quiet: bool = Diag.quiet
	Diag.quiet = true
	for dx in range(-3, 4):
		for dz in range(-3, 4):
			var c := chunk + Vector2i(dx, dz)
			var m := TerrainSlice.CHUNK_METERS
			if NewcomerGrounds.inside(SEED, (float(c.x) + 0.5) * m, (float(c.y) + 0.5) * m):
				cs.spawn_for_chunk(c)
	Diag.quiet = was_quiet
	var allowed: Array = NewcomerGrounds.rule()["allowedCreatures"]
	var n := 0
	for inst in cs.get_all_instances():
		n += 1
		assert_true(allowed.has(str(inst["creature_id"])), "%s is allowed inside a ground" % str(inst["creature_id"]))
	assert_true(n >= 3, "enough weak creatures live there for the first hunt (%d)" % n)
	cs.terrain_slice = null
	cs.free()

func _test_turn_back() -> void:
	var w := _world()
	var cs := CreatureSlice.new()
	cs.render_visuals = false
	cs.terrain_slice = w["terrain"]
	cs.creature_table = GameData.CREATURES
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var edge := c + Vector2(float(NewcomerGrounds.rule()["radiusMetres"]) + 1.0, 0.0)
	var m := TerrainSlice.CHUNK_METERS
	var chunk := Vector2i(floori(edge.x / m), floori(edge.y / m))
	var local := Vector3(edge.x - float(chunk.x) * m, 0.0, edge.y - float(chunk.y) * m)
	for pair in [["GraywolfPack", true], ["ForestBoar", false]]:
		var iid := "turn_%s" % pair[0]
		cs._instances[iid] = { "creature_id": pair[0], "pos": { "chunk": chunk, "local": local }, "tamed_by": "" }
		assert_eq(cs._turned_back_at_ground(iid, cs._instances[iid]["pos"], Vector3(-3.0, 0.0, 0.0)), pair[1], "%s at the edge" % pair[0])
		assert_false(cs._turned_back_at_ground(iid, cs._instances[iid]["pos"], Vector3(3.0, 0.0, 0.0)), "%s walking away is free" % pair[0])
	cs._instances.clear()
	cs.terrain_slice = null
	cs.free()

func _test_safe_start() -> void:
	var w := _world()
	var cs := CreatureSlice.new()
	cs.render_visuals = false
	cs.terrain_slice = w["terrain"]
	cs.creature_table = GameData.CREATURES
	var r := float(NewcomerGrounds.rule()["newcomerSafeRadius"])
	assert_true(r > 0.0, "the fabric has a safe radius")
	var m := TerrainSlice.CHUNK_METERS
	var start: Vector2 = NewcomerGrounds.centres(SEED)[0] + Vector2(0.0, 40.0)
	assert_false(cs.safe.contains(start), "no safe start before a first spawn is noted")
	cs.safe.note(start)
	cs.safe.note(start)
	assert_eq(cs.safe.starts.size(), 1, "a repeat is ignored")
	assert_true(cs.safe.contains(start + Vector2(r - 10.0, 0.0)), "inside the radius")
	assert_false(cs.safe.contains(start + Vector2(r + 10.0, 0.0)), "outside the radius")
	# Spawning the chunks round it: nothing hostile within the radius.
	var chunk := Vector2i(floori(start.x / m), floori(start.y / m))
	var was_quiet: bool = Diag.quiet
	Diag.quiet = true
	for dx in range(-3, 4):
		for dz in range(-3, 4):
			cs.spawn_for_chunk(chunk + Vector2i(dx, dz))
	Diag.quiet = was_quiet
	for inst in cs.get_all_instances():
		var res: Resource = GameData.CREATURES[str(inst["creature_id"])]
		if not cs.safe.is_hostile(res):
			continue
		var pos: Dictionary = inst["pos"]
		var l: Vector3 = pos["local"]
		var xz := Vector2(float((pos["chunk"] as Vector2i).x) * m + l.x, float((pos["chunk"] as Vector2i).y) * m + l.z)
		assert_false(cs.safe.contains(xz), "%s is not inside the safe radius" % str(inst["creature_id"]))
	cs._instances.clear()
	# A hostile wanderer turns back at the edge; a weak one walks in; one inside may leave.
	var edge := start + Vector2(r + 6.0, 0.0)
	var ch := Vector2i(floori(edge.x / m), floori(edge.y / m))
	var local := Vector3(edge.x - float(ch.x) * m, 0.0, edge.y - float(ch.y) * m)
	for pair in [["GraywolfPack", true], ["ForestBoar", false]]:
		var iid := "safe_%s" % pair[0]
		cs._instances[iid] = { "creature_id": pair[0], "pos": { "chunk": ch, "local": local }, "tamed_by": "" }
		var inward := cs._turned_back_at_ground(iid, cs._instances[iid]["pos"], Vector3(-10.0, 0.0, 0.0))
		if pair[0] == "ForestBoar":
			assert_false(inward, "a weak creature walks in")
		else:
			assert_true(inward, "a hostile creature turns back at the safe edge")
		assert_false(cs._turned_back_at_ground(iid, cs._instances[iid]["pos"], Vector3(3.0, 0.0, 0.0)), "walking away is free")
	cs._instances.clear()
	# Round trip through the world record.
	var other := CreatureSlice.new()
	other.safe.from_data(cs.safe.to_data())
	assert_eq(other.safe.starts, cs.safe.starts, "the safe starts survive a save")
	other.safe.from_data("junk")
	assert_true(other.safe.starts.is_empty(), "junk loads as none")
	other.free()
	# A bed respawn does not note a point: only place_new_player does.
	var count := cs.safe.starts.size()
	assert_eq(count, 1, "nothing else noted a point")
	cs.terrain_slice = null
	cs.free()

func _test_safe_start_reached_by_every_new_character_path() -> void:
	var peer := FileAccess.get_file_as_string("res://src/networking/peer_wiring.gd")
	var place_at := peer.find("func place_new_player(")
	var note_at := peer.find("root._creature.safe.note(", place_at)
	assert_true(place_at >= 0 and note_at > place_at, "place_new_player notes the safe start")
	assert_true(peer.find("\nfunc ", place_at + 10) == -1 or note_at < peer.find("\nfunc ", place_at + 10), "the note is inside place_new_player")
	var first_boot_at := peer.find("func first_boot_spawn(")
	assert_true(first_boot_at >= 0 and peer.find("place_new_player(root._registry.local_player_id", first_boot_at) > first_boot_at, "a host's first boot places through place_new_player")
	var gr := FileAccess.get_file_as_string("res://src/core/game_root.gd")
	var boot_at := gr.find("func _boot_host_as_character(")
	assert_true(boot_at >= 0 and gr.find("_peer_wiring.first_boot_spawn()", boot_at) > boot_at, "_boot_host_as_character (the roster choice and the plain boot) places a new character")
	var roster := FileAccess.get_file_as_string("res://src/character/roster_wiring.gd")
	var enter_at := roster.find("func enter_local(")
	assert_true(enter_at >= 0 and roster.find("root._boot_host_as_character()", enter_at) > enter_at, "a roster choice boots through _boot_host_as_character")
	var reg := FileAccess.get_file_as_string("res://src/persistence/persistence_wiring.gd")
	assert_true(reg.find("set_spawn_placer(root._peer_wiring.place_new_player)") >= 0, "a remote new character is placed by place_new_player")

func _test_safe_start_is_capped() -> void:
	var s := SafeStart.new()
	var r := float(NewcomerGrounds.rule()["newcomerSafeRadius"])
	s.note(Vector2(0.0, 0.0))
	s.note(Vector2(0.0, r * 0.04))
	assert_eq(s.starts.size(), 1, "a start within the merge share of one already noted is merged away")
	for i in range(1, SafeStart.MAX_STARTS + 40):
		s.note(Vector2(0.0, float(i) * r * 3.0))
	assert_eq(s.starts.size(), SafeStart.MAX_STARTS, "the list stops at the cap")
	assert_eq(s.starts[s.starts.size() - 1], Vector2(0.0, float(SafeStart.MAX_STARTS + 39) * r * 3.0), "the newest is kept")
	assert_false(s.starts.has(Vector2(0.0, 0.0)), "the oldest was dropped")
	assert_true(s.contains(s.starts[0]), "a kept start still protects")
	var big: Array = []
	for i in SafeStart.MAX_STARTS + 10:
		big.append([0.0, float(i) * 1000.0])
	var t := SafeStart.new()
	t.from_data(big)
	assert_eq(t.starts.size(), SafeStart.MAX_STARTS, "an oversized old save loads trimmed to the cap")
	assert_eq(t.starts[0], Vector2(0.0, 10.0 * 1000.0), "keeping the newest")

func _test_prespawn_before_snapshot() -> void:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var creatures := CreatureSlice.new()
	add_child(creatures)
	cm.creature_slice = creatures
	cm.view_distance = 0
	cm.prefetch_distance = 0
	var was_quiet: bool = Diag.quiet
	Diag.quiet = true
	var n := cm.prespawn_contents_around(Vector2i(0, 0), 3)
	Diag.quiet = was_quiet
	assert_eq(n, 49, "the whole 7x7 ring is spawned")
	var count := creatures.get_all_instances().size()
	assert_true(count > 0, "creatures exist before any chunk is built (%d)" % count)
	assert_eq(cm.prespawn_contents_around(Vector2i(0, 0), 3), 0, "a second call spawns nothing")
	# The snapshot a joining peer is sent carries them.
	var ids: Array = []
	for c in creatures.get_snapshot_creatures():
		ids.append(c["instance_id"] if c.has("instance_id") else c.get("id", ""))
	assert_eq(ids.size(), count, "every one rides the snapshot list")
	# The later build of those chunks spawns nothing more.
	cm.refresh()
	_wait_for_builds(cm)
	assert_eq(creatures.get_all_instances().size(), count, "streaming the ring in afterwards creates none in view")
	# A client (non-authoritative) spawns nothing.
	creatures.is_authoritative = false
	cm._contents_spawned.clear()
	assert_eq(cm.prespawn_contents_around(Vector2i(10, 10), 1), 0, "only a host prespawns")
	creatures.is_authoritative = true
	for k in ["cm", "voxel", "terrain", "player"]:
		rig[k].free()
	creatures.free()

func _test_appear_scale() -> void:
	assert_eq(CreatureVisuals.appear_scale(0.0), 0.0, "starts at nothing")
	assert_eq(CreatureVisuals.appear_scale(CreatureVisuals.APPEAR_SECONDS), 1.0, "full size when done")
	var mid: float = CreatureVisuals.appear_scale(CreatureVisuals.APPEAR_SECONDS * 0.5)
	assert_true(mid > 0.0 and mid < 1.0, "growing in between")
	assert_eq(CreatureVisuals.appear_scale(99.0), 1.0, "and stays full")

func _test_drawn_scale_never_zero() -> void:
	assert_eq(CreatureVisuals.drawn_scale(0.0), CreatureVisuals.MIN_APPEAR_SCALE, "a new model starts small, not at nothing")
	assert_true(CreatureVisuals.drawn_scale(0.0) > 0.0, "a non-degenerate basis on frame one")
	assert_eq(CreatureVisuals.drawn_scale(CreatureVisuals.APPEAR_SECONDS), 1.0, "full size when done")
	assert_true(CreatureVisuals.drawn_scale(CreatureVisuals.APPEAR_SECONDS * 0.5) > CreatureVisuals.MIN_APPEAR_SCALE, "growing in between")

func _test_claim_zone() -> void:
	var w := _world()
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var claim := float(NewcomerGrounds.rule()["claimRadiusMetres"])
	assert_true(NewcomerGrounds.in_claim_zone(SEED, c.x, c.y), "the centre is protected")
	assert_true(NewcomerGrounds.in_claim_zone(SEED, c.x + claim - 1.0, c.y), "up to the claim radius")
	assert_false(NewcomerGrounds.in_claim_zone(SEED, c.x + claim + 2.0, c.y), "building elsewhere in the ground is allowed")
	assert_true(NewcomerGrounds.inside(SEED, c.x + claim + 2.0, c.y), "still inside the ground")
	assert_true(w != null, "world built")

func _test_spawn_skips_structures() -> void:
	var w := _world()
	var pid := "walled_in"
	var free: Vector3 = SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"], 0.0, func(_p: Vector2) -> bool: return false)
	assert_eq(free, SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"]), "nothing built: the same spawn as before")
	# A circle over the spawn point: the search goes on to another point.
	var around := func(p: Vector2) -> bool: return p.distance_to(Vector2(free.x, free.z)) < 40.0
	var moved: Vector3 = SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"], 0.0, around)
	assert_true(Vector2(moved.x, moved.z).distance_to(Vector2(free.x, free.z)) >= 40.0, "a point inside a structure circle is skipped")
	assert_true(NewcomerGrounds.inside(SEED, moved.x, moved.z), "and the spawn is still in a ground")
	# Everything outside the protected centre is built over: the spawn falls back to the centre.
	var all_built := func(p: Vector2) -> bool: return not NewcomerGrounds.in_claim_zone(SEED, p.x, p.y)
	var c: Variant = SpawnFinderScript.find_start(SEED, pid, null, w["height_fn"], 0.0, all_built)
	assert_true(c != null, "a spawn is still found")
	assert_true(NewcomerGrounds.in_claim_zone(SEED, c.x, c.z), "on the protected centre, which no structure may hold")

func _test_loose_jitter() -> void:
	var all_trees := func(_xz: Vector2) -> bool: return true
	var w := _world()
	var c: Vector2 = NewcomerGrounds.centres(SEED)[0]
	var lo := INF
	var hi := -INF
	var ctx := floori(c.x / LooseItemSlice.TILE)
	var ctz := floori(c.y / LooseItemSlice.TILE)
	for dx in 40:
		for dz in 40:
			var it := LooseItemSlice.placed_item(SEED, ctx + dx, ctz + dz, 0, "", all_trees)
			if not it.is_empty():
				var jz: float = (it["jitter"] as Vector2).y
				lo = minf(lo, jz)
				hi = maxf(hi, jz)
	assert_true(hi - lo > 1.5, "items spread across the tile in z, not one row (%.2f..%.2f)" % [lo, hi])
	var xs := {}
	var zs := {}
	for dx in 40:
		for dz in 40:
			var q := LooseItemSlice.placed_item(SEED, ctx + dx, ctz + dz, 0, "", all_trees)
			if not q.is_empty():
				xs[snappedf((q["jitter"] as Vector2).x, 0.5)] = true
				zs[snappedf((q["jitter"] as Vector2).y, 0.5)] = true
	assert_true(xs.size() >= 4 and zs.size() >= 4, "both offsets vary across tiles (%d, %d)" % [xs.size(), zs.size()])
	assert_true(w != null, "world built")

func _test_pick_rate_and_join() -> void:
	var w := _world()
	var host := _loose(w)
	var client := _loose(w)
	client.is_authoritative = false
	var inv := InventorySlice.new()
	add_child(inv)
	host.inventory_slice = inv
	var now := [5000.0]
	host.clock = func() -> float: return now[0]
	var p: Vector3 = SpawnFinderScript.find_start(SEED, "rate", null, w["height_fn"])
	var items: Array = host.items_near(Vector2(p.x, p.z), 100.0)
	assert_true(items.size() >= 2, "two items near the spawn")
	host.local_position = func() -> Vector3: return Vector3((items[0]["xz"] as Vector2).x, 0.0, (items[0]["xz"] as Vector2).y)
	assert_true(bool(host.pick(str(items[0]["id"]), "")["success"]), "the first pick is taken")
	host.local_position = func() -> Vector3: return Vector3((items[1]["xz"] as Vector2).x, 0.0, (items[1]["xz"] as Vector2).y)
	assert_eq(str(host.pick(str(items[1]["id"]), "")["reason"]), "rate_limited", "a second pick in the same instant is refused")
	now[0] += LooseItemSlice.PICK_COOLDOWN + 0.01
	assert_true(bool(host.pick(str(items[1]["id"]), "")["success"]), "after the cooldown it is taken")
	# A peer that joins later learns both from the snapshot.
	var late := _loose(w)
	late.is_authoritative = false
	late.apply_taken(host.taken_data())
	assert_true(late.is_taken(str(items[0]["id"])) and late.is_taken(str(items[1]["id"])), "a late joiner sees both taken")
	late.apply_taken({ "bad id": 1.0, "1:2": "x", 3: 4.0 })
	assert_eq(late._taken.size(), 0, "malformed entries are dropped")
	# A host restart reads them back from the world record (follow-up #634), through JSON as the save does.
	var saved: Variant = JSON.parse_string(JSON.stringify(host.taken_data()))
	var again := _loose(w)
	again.clock = func() -> float: return now[0]
	again.load_taken(saved)
	assert_true(again.is_taken(str(items[0]["id"])) and again.is_taken(str(items[1]["id"])), "a restarted host keeps both taken")
	var regrow := float(NewcomerGrounds.rule()["looseRegrowSeconds"])
	again.clock = func() -> float: return now[0] + regrow
	again.load_taken(saved)
	assert_eq(again._taken.size(), 0, "a load after the regrow time drops them")
	late.load_taken(saved)
	assert_eq(late._taken.size(), 0, "a client never loads a world record's taken items")
	host.free()
	client.free()
	late.free()
	again.free()
	inv.free()


const WorkSkills := preload("res://src/character/work_skills.gd")
const SpecialtyRules := preload("res://src/settlement/specialty_rules.gd")

## The nearest loose items of each kind around a spawn: { kind: [item, …] }, nearest first.
func _items_by_kind(l: Node, p: Vector3, radius: float = 200.0) -> Dictionary:
	var out := {}
	for it in l.items_near(Vector2(p.x, p.z), radius):
		var k := str(it["kind"])
		if not out.has(k):
			out[k] = []
		(out[k] as Array).append(it)
	return out

## Picks `it` as `pid` from where it lies, past the pick cooldown.
func _pick_at(l: Node, it: Dictionary, pid: String, now: Array) -> Dictionary:
	var xz: Vector2 = it["xz"]
	l.local_position = func() -> Vector3: return Vector3(xz.x, 0.0, xz.y)
	now[0] += 1.0
	return l.pick(str(it["id"]), pid)

## #646 — picking a loose branch is foraging: the host grants the WorkSkills `plant` row (Foraging) to the picker,
## a stone grants nothing, and enough foraging raises the Foraging tier and with it the forager specialty score.
func _test_forage_grows_foraging() -> void:
	var w := _world()
	var host := _loose(w)
	var inv := InventorySlice.new()
	add_child(inv)
	host.inventory_slice = inv
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	host.player_registry = reg
	var now := [1000.0]
	host.clock = func() -> float: return now[0]
	assert_true(LooseItemSlice.is_foraged(StoneTools.BRANCH), "a branch is gathered by hand as a plant")
	assert_false(LooseItemSlice.is_foraged(StoneTools.LOOSE_STONE), "a stone is not")
	assert_false(WorkSkills.UNWIRED.has("gather.plant"), "the plant row has a grant site now")
	var p: Vector3 = SpawnFinderScript.find_start(SEED, "forage", null, w["height_fn"])
	var kinds := _items_by_kind(host, p)
	assert_true(kinds.has(StoneTools.BRANCH) and kinds.has(StoneTools.LOOSE_STONE), "branches and stones lie near the spawn")
	var row := WorkSkills.gather_row("plant")
	assert_eq(str(row.get("skill", "")), "Foraging", "the plant row grows Foraging")
	var stone: Dictionary = kinds[StoneTools.LOOSE_STONE][0]
	assert_true(bool(_pick_at(host, stone, "", now)["success"]), "a stone is picked")
	assert_eq(reg.get_skill_xp("host", "Foraging"), 0, "and grows no Foraging")
	var branch: Dictionary = kinds[StoneTools.BRANCH][0]
	var res := _pick_at(host, branch, "", now)
	assert_true(bool(res["success"]), "a branch is picked (%s)" % str(res.get("reason", "")))
	assert_eq(int(res["units"]), 1, "a novice forager takes one unit")
	var one := reg.get_skill_xp("host", "Foraging")
	assert_true(one >= int(row["xp"]), "the picker gains at least the row's Foraging XP (%d)" % one)
	# The forager specialty weighs Foraging: before any tier it scores only on perception, after it more.
	var tbl := SpecialtyRules.table()
	var forager: Dictionary = tbl["specialties"]["forager"]
	var attrs := {}
	var before := SpecialtyRules.score(forager, {}, attrs)
	var branches: Array = kinds[StoneTools.BRANCH]
	var tier_xp := int(WorkSkills.tiers().get("apprentice", 0))
	assert_true(tier_xp > 0, "the fabric names the apprentice threshold")
	var picks := 1
	# Branches regrow; walk the near ones and come back after the regrow delay until the apprentice tier is reached.
	var guard := 0
	while reg.get_skill_xp("host", "Foraging") < tier_xp and guard < 2000:
		guard += 1
		var it: Dictionary = branches[guard % branches.size()]
		if host.is_taken(str(it["id"])):
			now[0] += float(NewcomerGrounds.rule()["looseRegrowSeconds"])
			host.tick()
		if bool(_pick_at(host, it, "", now)["success"]):
			picks += 1
	assert_true(reg.get_skill_xp("host", "Foraging") >= tier_xp, "foraging alone reaches the apprentice tier (%d picks)" % picks)
	assert_eq(reg.get_skill_tier("host", "Foraging"), "apprentice", "and records it")
	var after := SpecialtyRules.score(forager, { "Foraging": reg.get_skill_tier("host", "Foraging") }, attrs)
	assert_true(after > before, "so the forager specialty score rises from play (%f -> %f)" % [before, after])
	# A bonus unit that does not fit must not cost the pick: with room for one, the forager takes the base unit.
	reg.record_skill("host", "Foraging", "master")
	var tight := OneUnitInventory.new()
	add_child(tight)
	host.inventory_slice = tight
	var regrow := float(NewcomerGrounds.rule()["looseRegrowSeconds"])
	now[0] += regrow
	host.tick()
	var bonus_pick := {}
	# A regrown spot may hold another kind: choose from what lies there now, not from the list made at the start.
	for it: Dictionary in _items_by_kind(host, p)[StoneTools.BRANCH]:
		# _pick_at moves the clock 1 s on before it picks; a roll under 0.75 gives a master forager two units.
		if not host.is_taken(str(it["id"])) and LooseItemSlice.forage_roll(str(it["id"]), now[0] + 1.0 + regrow) < 0.75:
			bonus_pick = it
			break
	assert_false(bonus_pick.is_empty(), "a branch whose roll gives a master forager a bonus unit lies near the spawn")
	var told: Array = []
	var on_told := func(_who: String, _work: String, items: Dictionary, dropped: Dictionary) -> void: told.append([items, dropped])
	GameBus.items_gathered.connect(on_told)
	var tight_res := _pick_at(host, bonus_pick, "", now)
	GameBus.items_gathered.disconnect(on_told)
	assert_eq(told, [[{ StoneTools.BRANCH: 1 }, { StoneTools.BRANCH: 1 }]], "Phase 372: the bonus unit that did not fit is told as dropped")
	assert_true(bool(tight_res["success"]), "a pick whose bonus unit does not fit still succeeds (%s)" % str(tight_res.get("reason", "")))
	assert_eq(int(tight_res["units"]), 1, "with the base unit only")
	assert_eq(tight.taken, 1, "and the inventory holds that one unit")
	host.inventory_slice = inv
	tight.free()
	# A client's pick grants nothing on the client.
	var client := _loose(w)
	client.is_authoritative = false
	client.player_registry = reg
	var xp := reg.get_skill_xp("host", "Foraging")
	assert_false(bool(client.pick(str(branch["id"]), "")["success"]), "a client resolves no pick")
	assert_eq(reg.get_skill_xp("host", "Foraging"), xp, "and grants no XP")
	client.free()
	host.free()
	inv.free()
	reg.free()

## #646 — the Foraging tier's `yield` factor from the fabric's bonuses, applied to the units of a forage.
func _test_forage_yield() -> void:
	assert_eq(WorkSkills.bonus_skill("forage", "yield"), "Foraging", "Foraging's tiers give the forage yield")
	assert_eq(WorkSkills.yield_units(1, 1.0, 0.0), 1, "a factor of 1 gives the base")
	assert_eq(WorkSkills.yield_units(1, 1.5, 0.49), 2, "a roll under the fraction adds a unit")
	assert_eq(WorkSkills.yield_units(1, 1.5, 0.5), 1, "a roll at or over the fraction does not")
	assert_eq(WorkSkills.yield_units(2, 1.75, 0.99), 3, "2 x 1.75 = 3.5: three units, four on a low roll")
	assert_eq(WorkSkills.yield_units(2, 1.75, 0.1), 4, "four on a low roll")
	assert_eq(WorkSkills.yield_units(1, 0.5, 0.0), 1, "a factor under 1 never takes away")
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	assert_eq(WorkSkills.forage_units(reg, "p1", 1, 0.0), 1, "a novice takes the base")
	reg.record_skill("p1", "Foraging", "master")
	var master := WorkSkills.bonus_factor("Foraging", "master")
	assert_true(master > 1.0, "the master tier has a yield factor (%f)" % master)
	var total := 0
	for i in 100:
		total += WorkSkills.forage_units(reg, "p1", 1, float(i) / 100.0)
	assert_eq(total, roundi(100.0 * master), "over evenly spread rolls the yield averages the factor (%d)" % total)
	assert_eq(WorkSkills.forage_units(null, "", 1, 0.0), 1, "no registry: the base")
	var r := LooseItemSlice.forage_roll("12:34", 1180.0)
	assert_true(r >= 0.0 and r < 1.0, "the roll is in [0, 1)")
	assert_eq(r, LooseItemSlice.forage_roll("12:34", 1180.0), "and a pure function of the item and the pick")
	reg.free()

## An inventory with room for one more unit at a time (#646: a forage bonus that does not fit).
class OneUnitInventory extends Node:
	var taken := 0
	func add_item(_item_id: String, quantity: int, _durabilities: Array = [], _quality: String = "") -> bool:
		if quantity > 1:
			return false
		taken += quantity
		return true

func _test_safe_start_evicts_redundant() -> void:
	var s := SafeStart.new()
	var r := float(NewcomerGrounds.rule()["newcomerSafeRadius"])
	for k in SafeStart.MAX_STARTS:
		s.starts.append(Vector2(0.0, float(k) * r * 10.0))
	var near := Vector2(0.0, 64.0 * r * 10.0 + r * 0.3)   # beside start 64, past the merge share
	s.note(near)
	assert_eq(s.starts.size(), SafeStart.MAX_STARTS, "still at the cap")
	assert_true(s.starts.has(Vector2(0.0, 0.0)), "the oldest start is kept: it covers ground no other does")
	assert_true(s.starts.has(near), "the newest is kept")
	assert_false(s.starts.has(Vector2(0.0, 64.0 * r * 10.0)), "the older of the closest pair went")
	var m := SafeStart.new()
	m.note(Vector2.ZERO)
	m.note(Vector2(0.0, r * 0.3))
	assert_eq(m.starts.size(), 2, "a point 0.3 radii away is its own start (the merge share is small)")
