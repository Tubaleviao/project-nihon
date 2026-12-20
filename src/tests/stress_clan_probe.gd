extends Node
## Phase 202 — the host's half of the `clan` stress scenario. Attached to a `--server --stress-host`
## boot that also carries `--stress-clan <out.json>`. It reads the host's own world record (clans,
## skills, structures, chests, completed trades, whispers, refusals) and never trusts a bot's word.
##
## Twice a second it writes `<out>.live` (the evidence the bots wait on, so each beat starts when the
## host shows the last one happened); when the stop file appears it writes `<out>` with the final
## `world` record for `StressClanRules.failures`.

const StressClanRules := preload("res://src/tests/stress_clan_rules.gd")

const POLL_S := 0.25
## The nearest trees are listed at most this often (the bots read them once; sorting every tree each poll is waste).
const TREES_EVERY_S := 2.0
const TREES_LISTED := 12
## #571 flake: the clan's spawn can stand on treeless land and a tree exists on the host only once a player
## streams its chunk in, so waiting for trees where the bots wander (30 m) was a race on a slow runner. The
## chop chain walks to the nearest chunk, within this Chebyshev radius, whose 3x3 neighbourhood the
## generator grows at least FOREST_TREES trees in.
const FOREST_RADIUS_CHUNKS := 10
const FOREST_TREES := 12
## Phase 268 — the smith makes its carpentry bench and forge from loose branches and stones: the nearest untaken
## loose items of each kind around the forest, listed with the trees, at most this many per kind, within this radius.
const LOOSE_LISTED := 16
## Phase 318: outside a newcomer ground a stone is 0.3 of a forest tile's loose items and a branch lies only by a tree, so the
## nearest ten stones can lie past 120 m.
const LOOSE_RADIUS := 240.0
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
## Phase 300/303 — a dig is a brush at the aimed point and bare hands cut soil only, so the digger makes a stone pick
## and digs the Ferrite the chest chain spends where the host knows it lies: the nearest column round the clan with
## Ferrite at most FERRITE_MAX_BLOCKS down (the tutorial's own `ore_near_surface` search), found once.
const FERRITE_MAX_BLOCKS := 16
const FERRITE_RADIUS_M := 48.0
## The aim sits this far under the vein's top, so the pick's sphere (0.5 m, a little more with the tier) stays in it.
const FERRITE_AIM_BELOW_M := 0.55
const CLAN_NAME_ARG := "--stress-clan-name"
## Phase 262 — the starting kit is empty, and the clan scenario's chop and build beats need an axe and a hammer.
## This probe exists only on a `--server --stress-host --stress-clan` boot, so it is a test-only path no real
## play can reach: each bot, once its character is created, gets the tools the pre-262 kit gave. The bench and
## the forge are not given: the chest chain makes and places its own (Phase 268), and a spare forge in every
## pack weighed the smith past its cap, so its loose-item pickups were refused and no chest was made.
const BOT_TOOLS := [["CarpenterAxe", 1], ["StoneHammer", 1], ["StoneShovel", 1]]   # Phase 363: soil is dug with a shovel in hand

var out_path := ""
var stop_path := ""
var clan_name := "Stressers"
var _root: Node = null
var _poll := 0.0
var _t0_ms := 0
var _trades := 0
var _trees: Array = []
var _trees_at := -INF
## [id, kind, x, z] of the nearest loose items (`_nearest_loose`), refreshed with the trees.
var _loose: Array = []
## The same round the clan itself (`loose_home`): the digger's stone pick is made before anyone walks to the forest,
## and the host holds loose items only in chunks a player streams in.
var _loose_home: Array = []
## [x, z] of the forest the chop chain walks to (`_find_forest`), found once the clan is full; [] before.
var _forest: Array = []
## [chunk x, chunk y, local x, local y, local z] of the digger's Ferrite aim (`_find_ferrite`), [] before it is found.
var _ferrite: Array = []
## The tile of that aim: its column's solid runs go out live (`ferrite_runs`, [[bottom, top], ...]) so the digger aims
## each dig after the first at the floor of the pit it opened, a face the host mines, not at a fixed depth.
var _ferrite_tile := Vector2i(0, 0)
var _ferrite_tried := false
var _whisper_count := 0
## First wall second (since attach) each flag became true.
var _seen: Dictionary = {}
## Refusals: [{ "who", "kind", "key" }] from chest_resolved and system_message.
var _refusals: Array = []
var _private_seen := false
var _private_gone := false
var _written := false
var _last_full: Dictionary = {}
## Player ids already given BOT_TOOLS.
var _equipped: Dictionary = {}

static func attach(root: Node) -> void:
	var args := Array(OS.get_cmdline_user_args())
	var i := args.find("--stress-clan")
	if i < 0 or i + 1 >= args.size() or not root._is_server:
		return
	var probe: Node = (load("res://src/tests/stress_clan_probe.gd") as GDScript).new()
	probe.name = "StressClanProbe"
	probe.out_path = str(args[i + 1])
	var s := args.find("--stress-stop")
	probe.stop_path = str(args[s + 1]) if s >= 0 and s + 1 < args.size() else ""
	var n := args.find(CLAN_NAME_ARG)
	if n >= 0 and n + 1 < args.size():
		probe.clan_name = str(args[n + 1])
	probe._root = root
	root.add_child(probe)

func _ready() -> void:
	_t0_ms = Time.get_ticks_msec()
	GameBus.chat_posted.connect(func(channel: String, _s: String, _t: String, _target: String):
		if channel == "whisper":
			_whisper_count += 1)
	GameBus.trade_completed.connect(func(_t: Dictionary): _trades += 1)
	GameBus.chest_resolved.connect(func(pid: String, action: String, ok: bool, reason: String):
		if not ok:
			_refusals.append({ "who": pid, "kind": "chest_" + action, "key": reason }))
	GameBus.system_message.connect(func(key: String, _a: Array, target: String):
		if key.contains("refus") or key.contains("foreign") or key.contains("not_owner") or key.contains("denied"):
			_refusals.append({ "who": target, "kind": "message", "key": key }))

func _wall_s() -> float:
	return float(Time.get_ticks_msec() - _t0_ms) / 1000.0

func _process(delta: float) -> void:
	_poll += delta
	if _poll < POLL_S:
		return
	_poll = 0.0
	_give_bot_tools()
	var world := world_record()
	_note(world)
	# Once the bots leave their pack and skill records go; the final record is the last one with every member's skills.
	if int(world["members"]) >= StressClanRules.MEMBERS and int(world["skilled_members"]) >= int(world["members"]):
		_last_full = world
	var live := { "seen": _seen, "world": world, "refusals": _refusals }
	_write(out_path + ".live", live)
	if stop_path != "" and FileAccess.file_exists(stop_path) and not _written:
		_written = true
		_write(out_path, { "world": _last_full if not _last_full.is_empty() else world, "seen": _seen, "refusals": _refusals })

## Test-only: every connected, created bot gets BOT_TOOLS once, mirrored to its client like any pack change.
func _give_bot_tools() -> void:
	var reg: Node = _root._registry
	for peer: Variant in reg.get_bound_peer_ids():
		var pid := str(reg._peer_ids.get(peer, ""))
		if pid == "" or _equipped.has(pid) or str(reg.creation_of(pid).get("state", "")) != "created":
			continue
		var inv: Node = reg.get_inventory(pid)
		if inv == null:
			continue
		_equipped[pid] = true
		for t: Array in BOT_TOOLS:
			inv.add_item(str(t[0]), int(t[1]))
		GameBus.inventory_synced.emit(pid, inv.get_contents(), inv.get_durability_data())

func _note(world: Dictionary) -> void:
	var flags := {
		"found": int(world["clans"]) > 0,
		"invites_3": int(world["members"]) + (world["invited_ids"] as Array).size() >= StressClanRules.MEMBERS,
		"members_4": int(world["members"]) >= StressClanRules.MEMBERS,
		"skills_4": int(world["skilled_members"]) >= StressClanRules.MEMBERS,
		"skills_differ": StressClanRules.distinct_top_skills(world["skills"]) >= 2,
		"whisper": int(world["whispers"]) > 0,
		"trade": int(world["trades"]) > 0,
		"structure": int(world["structures"]) > 0,
		"chest_clan": str(world["chest_access"]) == "clan",
		"chest_item": int(world["chest_items"]) > 0,
		"private": _private_seen,
		"private_gone": _private_gone,
	}
	for k: String in flags:
		if bool(flags[k]) and not _seen.has(k):
			_seen[k] = _wall_s()

## The host's world record, read from its own slices.
func world_record() -> Dictionary:
	var clans: Node = _root._clans
	var best_id := ""
	var best_n := -1
	for id: Variant in clans.ids():
		var n := ((clans.get_clan(str(id)).get("members", {})) as Dictionary).size()
		if n > best_n:
			best_n = n
			best_id = str(id)
	var members: Dictionary = clans.get_clan(best_id).get("members", {}) if best_id != "" else {}
	var skills := {}
	var skilled := 0
	for pid: Variant in members.keys():
		var xp: Variant = _root._registry.get_record(str(pid)).get("skill_xp", {})
		skills[str(pid)] = xp if xp is Dictionary else {}
		if (skills[str(pid)] as Dictionary).size() > 0:
			skilled += 1
	var owned := 0
	var private_now := 0
	for sid: Variant in _root._structures.ids():
		var s: Dictionary = _root._structures.get_structure(int(sid))
		if str(s.get("kind", "")) == "clan" and str(s.get("owner", "")) == best_id:
			owned += 1
		elif str(s.get("kind", "")) == "private":
			private_now += 1
	if private_now > 0:
		_private_seen = true
	elif _private_seen:
		_private_gone = true
	var access := ""
	var items := 0
	for cid: Variant in _root._chests.ids():
		var lock: Dictionary = _root._chests.get_lock(str(cid))
		if best_id != "" and str(lock.get("owner", "")) == best_id and str(lock.get("kind", "")) == "clan":
			access = str(lock.get("mode", ""))
			for q: Variant in (_root._chests.items_of(str(cid)) as Dictionary).values():
				items += int(q)
	var invited: Array = (clans.get_clan(best_id).get("invites", {}) as Dictionary).keys() if best_id != "" else []
	var inventories := {}
	for pid: Variant in members.keys():
		var inv: Node = _root._registry.get_inventory(str(pid))
		inventories[str(pid)] = (inv._contents as Dictionary).duplicate() if inv != null and "_contents" in inv else {}
		if inv != null:
			for held: String in ["Chest", "FerriteIngot", "CarpentryBench", "Forge", "StonePick"]:
				if inv.get_item_count(held) > 0:
					inventories[str(pid)][held] = inv.get_item_count(held)
	var techs := {}
	for pid: Variant in members.keys():
		techs[str(pid)] = _root._technology.get_statuses(str(pid))
	if _forest.is_empty() and members.size() >= StressClanRules.MEMBERS:
		_forest = _find_forest(_clan_centre(members))
	if not _forest.is_empty():
		_clear_creatures_near(members)
	if not _ferrite_tried and members.size() >= StressClanRules.MEMBERS:
		_ferrite_tried = true
		_ferrite = _find_ferrite(_clan_centre(members))
	if _wall_s() - _trees_at >= TREES_EVERY_S:
		_trees_at = _wall_s()
		var at := Vector2(float(_forest[0]), float(_forest[1])) if not _forest.is_empty() else _clan_centre(members)
		_trees = _nearest_trees(at)
		_loose = _nearest_loose(at)
		_loose_home = _nearest_loose(_clan_centre(members))
	return {
		"techs": techs, "trees": _trees, "forest": _forest, "loose": _loose, "loose_home": _loose_home, "ferrite": _ferrite, "ferrite_runs": _ferrite_runs(), "inventories": inventories, "trade_ids": _root._trade._trades.keys(),
		"clans": clans.count(), "clan_id": best_id, "members": members.size(), "member_ids": members.keys(),
		"invited_ids": invited, "skills": skills, "skilled_members": skilled, "trades": _trades, "structures": owned,
		"chest_access": access, "chest_items": items, "whispers": _whispers(),
	}

## Where the clan stands: the mean ground position of its members the host knows, the world origin before that.
## Phase 259 — a hit cancels timed work, and the forest's hawks hit a chopping bot every second, so the chop chain
## never finished a 4 s hold. The scenario tests the clan loop, not combat: once the bots head for the forest, the
## host removes creatures within `CREATURE_CLEAR_M` of a member (the playtest bot clears round its body the same way).
const CREATURE_CLEAR_M := 40.0

func _clear_creatures_near(members: Dictionary) -> void:
	var creatures: Node = _root._creature
	for pid: Variant in members.keys():
		var p: Variant = _root._chest_wiring.player_pos(str(pid))
		if not p is Vector3:
			continue
		for iid: Variant in creatures._instances.keys():
			var c: Vector3 = (creatures._instances[iid] as Dictionary)["position"]
			if Vector2(c.x - (p as Vector3).x, c.z - (p as Vector3).z).length() <= CREATURE_CLEAR_M:
				creatures.despawn_instance(str(iid))

## The digger's aim in the nearest column round `centre` with Ferrite near the surface, from the host's own columns.
func _find_ferrite(centre: Vector2) -> Array:
	var voxel: Node = _root._voxel
	if voxel == null:
		return []
	var origin := Vector2i(floori(centre.x / VoxelConsts.TILE_SIZE), floori(centre.y / VoxelConsts.TILE_SIZE))
	var hit := TutorialMarker.find_ore_near_surface(origin,
		{ "item": "Ferrite", "maxDepthBlocks": FERRITE_MAX_BLOCKS, "radiusMetres": FERRITE_RADIUS_M },
		func(t: Vector2i) -> Array: return voxel.get_runs_at_tile(t),
		func(t: Vector2i, span: Dictionary) -> Dictionary: return voxel.natural_yield(t, span))
	if hit.is_empty():
		print("[Clan] no Ferrite within %.0f m of the clan" % FERRITE_RADIUS_M)
		return []
	var tile: Vector2i = hit["tile"]
	_ferrite_tile = tile
	var runs: Array = voxel.get_runs_at_tile(tile)
	var vein_top := float((runs[-1] as Dictionary)["top"]) - float(int(hit["depth_blocks"]) - 1) * VoxelConsts.STEP_HEIGHT
	var at: Dictionary = TutorialMarker.tile_world_pos(tile, vein_top - FERRITE_AIM_BELOW_M)
	var c: Vector2i = at["chunk"]
	var l: Vector3 = at["local"]
	print("[Clan] Ferrite at tile %s, %d blocks down" % [str(tile), int(hit["depth_blocks"])])
	return [c.x, c.y, l.x, l.y, l.z]

func _ferrite_runs() -> Array:
	var out: Array = []
	if _ferrite.is_empty() or _root._voxel == null:
		return out
	for r: Dictionary in _root._voxel.get_runs_at_tile(_ferrite_tile):
		out.append([float(r["bottom"]), float(r["top"])])
	return out

func _clan_centre(members: Dictionary) -> Vector2:
	var sum := Vector2.ZERO
	var n := 0
	for pid: Variant in members.keys():
		var p: Variant = _root._chest_wiring.player_pos(str(pid))
		if p is Vector3:
			sum += Vector2((p as Vector3).x, (p as Vector3).z)
			n += 1
	return sum / float(n) if n > 0 else Vector2.ZERO

## The ground point [x, z] at the centre of the chunk nearest `centre` whose 3x3 neighbourhood the generator
## grows at least `FOREST_TREES` trees in (`TreeSlice._budget_of`, so it does not wait on streaming); the
## centre of the clan's own chunk when none is within `FOREST_RADIUS_CHUNKS`.
func _find_forest(centre: Vector2) -> Array:
	var tree: Node = _root._tree
	var size := float(TerrainSlice.CHUNK_METERS)
	var c0 := Vector2i(floori(centre.x / size), floori(centre.y / size))
	var counts := {}
	var r := FOREST_RADIUS_CHUNKS + 1
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := c0 + Vector2i(dx, dz)
			counts[c] = int(tree._budget_of(c, tree._chunk_biome(c)))
	var best := c0
	var best_d := INF
	for dz in range(-FOREST_RADIUS_CHUNKS, FOREST_RADIUS_CHUNKS + 1):
		for dx in range(-FOREST_RADIUS_CHUNKS, FOREST_RADIUS_CHUNKS + 1):
			var c := c0 + Vector2i(dx, dz)
			var d := Vector2(float(dx), float(dz)).length()
			if d >= best_d:
				continue
			var sum := 0
			for oz in range(-1, 2):
				for ox in range(-1, 2):
					sum += int(counts[c + Vector2i(ox, oz)])
			if sum >= FOREST_TREES:
				best_d = d
				best = c
	return [(float(best.x) + 0.5) * size, (float(best.y) + 0.5) * size]

## The `LOOSE_LISTED` untaken loose items of each kind nearest `centre` (within `LOOSE_RADIUS`), as [id, kind, x, z],
## nearest first. The host's own `LooseItemSlice` names them, so a bot picks only what the host would give.
func _nearest_loose(centre: Vector2) -> Array:
	if _root._loose == null:
		return []
	var items: Array = _root._loose.items_near(centre, LOOSE_RADIUS)
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a["xz"] as Vector2).distance_to(centre) < (b["xz"] as Vector2).distance_to(centre))
	var per_kind := {}
	var out: Array = []
	for it: Dictionary in items:
		var kind := str(it["kind"])
		if int(per_kind.get(kind, 0)) >= LOOSE_LISTED:
			continue
		per_kind[kind] = int(per_kind.get(kind, 0)) + 1
		out.append([str(it["id"]), kind, (it["xz"] as Vector2).x, (it["xz"] as Vector2).y])
	return out

## The `TREES_LISTED` trees nearest `centre` as [id, x, z], nearest first, kept by insertion (no full sort).
func _nearest_trees(centre: Vector2) -> Array:
	var best: Array = []   # [id, x, z, distance]
	for tid: Variant in _root._tree._trees.keys():
		var tp: Vector3 = _root._tree._trees[tid]["position"]
		var d := Vector2(tp.x, tp.z).distance_to(centre)
		if best.size() >= TREES_LISTED and d >= float((best.back() as Array)[3]):
			continue
		var at := best.size()
		while at > 0 and float((best[at - 1] as Array)[3]) > d:
			at -= 1
		best.insert(at, [str(tid), tp.x, tp.z, d])
		if best.size() > TREES_LISTED:
			best.pop_back()
	return best.map(func(t: Array) -> Array: return t.slice(0, 3))

func _whispers() -> int:
	return _whisper_count

func _write(path: String, data: Dictionary) -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()
	DirAccess.rename_absolute(tmp, path)
