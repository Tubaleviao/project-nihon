extends Node
## Phase 202 — the `clan` scenario, bot side. Five bots (four clan members and an outsider, bot index 4)
## play the clan loop through their ENet connections: every action is the packet a real client sends
## (`clan_intent`, `chat_intent`, `trade_*_intent`, `block_edit_intent`, `chest_intent`, ...), so the host
## validates it as it would a player's. The only admin command is `/time`, and every use is recorded.
##
## A beat starts when the host's probe (`StressClanProbe`, `<live>` file) shows the last one happened, and
## passes when the host's own record shows this one did. The bots never decide a verdict from what they sent.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const StressClanRules := preload("res://src/tests/stress_clan_rules.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")

const FOUNDER := 0
const OUTSIDER := 4
## Seconds between two reads of the probe's loose-item listing (it refreshes with the trees, every 2 s).
const TREES_WAIT_S := 2.5
## Ferrite the smith spends in the chest chain: 4 researching smithing, 2 for the ingot.
const SMITH_FERRITE := 6
## Most layers the smith digs looking for that Ferrite. Phase 320: 16, not 10: the dig starts at the surface, and
## Ferrite 16 blocks (2 m) down takes a few soil layers with bare hands (0.35 m brush) before the pick reaches it.
const DIG_MAX := 16
## Phase 300 — the work beat's soil digs (a shovelful each, Phase 370: about one Soil, 1.5 kg; the mates still take the wood they chop):
## per bot, the mason's (it then places all it dug, so Building tops its Mining), the spacing of one bot's spots and
## the rows (wider than a hands sphere and its blend), and the depths under the anchor a spot is aimed at, in order
## (deep enough that the whole sphere is in the topsoil, which is about 2 m at a newcomer spawn).
const SOIL_DIGS := 2
const MASON_DIGS := 1
const SPOT_SPACING := 1.3
const SOIL_AIM_DEPTHS := [1.5, 2.1, 0.9]
const SOIL_MORE_DIGS := 4   # further digs of `_dig_until_soil`; one stone-shovel dig cuts about a whole item
## Phase 320 — the bots' walking pace: under the host's on-foot cap (PlayerSlice.SPEED × RoadWiring.FOOT_SLACK = 5.6 m/s),
## so the host never pulls a walking bot back. 6 m/s was over it, and every pull-back teleport reset the bot's anchor.
const WALK_STEP_M := 2.0
const WALK_STEP_S := 0.5
## The longest one `_walk` keeps going before it gives up (a 1 km walk at 4 m/s is 250 s).
const WALK_MAX_S := 400.0
## Thornwood the chest chain spends: TechBasicCarpentry 4 and four plank mills of 2.
const CHAIN_THORNWOOD := 12

var bots: Array = []
var live_path := ""
var out_path := ""
var clan_name := "Stressers"
var beats: Array = []
var admin: Array = []
var done := false

var _t0_ms := 0
var _skipped_s := 0.0
## Wall second the last beat ended: each beat runs from there, so the beats cover the whole run (#571).
var _last_end := 0.0

func _wall_s() -> float:
	return float(Time.get_ticks_msec() - _t0_ms) / 1000.0

func _slice(i: int) -> Node:
	return (bots[i] as Dictionary)["slice"]

## The host probe's latest evidence (`{}` before the first write).
func live() -> Dictionary:
	if live_path == "" or not FileAccess.file_exists(live_path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(live_path))
	return data if data is Dictionary else {}

func _seen(flag: String) -> bool:
	return (live().get("seen", {}) as Dictionary).has(flag)

func _all_ready() -> bool:
	if bots.size() < StressClanRules.MEMBERS + StressClanRules.OUTSIDERS:
		return false
	for i in range(StressClanRules.MEMBERS + StressClanRules.OUTSIDERS):
		if not bool(_slice(i).snapshot_done):
			return false
	return true

## Wait until `cond` is true or `timeout_s` of wall time passed; true when it held.
func _until(cond: Callable, timeout_s: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return true
		await get_tree().create_timer(0.25).timeout
	return cond.call()

func _beat(id: String, evidence: String, ok: bool, refusal: String = "") -> void:
	var now := _wall_s()
	var dur := now - _last_end
	_last_end = now
	beats.append(StressClanRules.beat(id, dur, dur, 0.0, evidence, ok, refusal))
	print("[Clan] beat %s %s (%.1f s) %s" % [id, "ok" if ok else "FAIL", dur, evidence])

## Run every beat in order. A failed beat stops the scenario (later beats depend on it).
func run() -> void:
	_t0_ms = Time.get_ticks_msec()
	var ready := await _until(_all_ready, 60.0)
	_beat("join", "5 of 5 bots hold a join snapshot" if ready else "bots without a join snapshot", ready)
	if not ready:
		return _finish()
	# Every bot creates its character. Phase 262: the kit is empty; the host probe (test-only) hands each bot an axe and a hammer.
	for i in range(bots.size()):
		_slice(i).send_create("Stressbot" + char(97 + i))
		await get_tree().create_timer(0.2).timeout
	await get_tree().create_timer(1.0).timeout
	# found: bot 0 founds the clan by name; the host's clan list is the evidence.
	_slice(FOUNDER).send_clan("found", { "name": clan_name })
	var found := await _until(func(): return _seen("found"), 15.0)
	_beat("found", "host lists clan '%s' (id %s)" % [clan_name, str(live().get("world", {}).get("clan_id", ""))], found)
	if not found:
		return _finish()
	# invite: the founder invites each of the other three by handle.
	for i in range(1, StressClanRules.MEMBERS):
		_slice(FOUNDER).send_clan("invite", { "target": str(_slice(i).claimed_handle) })
		await get_tree().create_timer(0.6).timeout   # past the clan intent interval
	var invited := await _until(func(): return _seen("invites_3"), 6.0)
	# A dropped or rate-limited invite: send it again for whoever the host does not list as invited.
	for _round in range(3):
		if invited:
			break
		var pending: Array = live().get("world", {}).get("invited_ids", [])
		for i in range(1, StressClanRules.MEMBERS):
			if not pending.has(str(_slice(i).claimed_player_id)):
				_slice(FOUNDER).send_clan("invite", { "target": str(_slice(i).claimed_handle) })
				await get_tree().create_timer(0.6).timeout
		invited = await _until(func(): return _seen("invites_3"), 4.0)
	_beat("invite", "host lists %d pending invite(s)" % (live().get("world", {}).get("invited_ids", []) as Array).size(), invited)
	if not invited:
		return _finish()
	# accept: each invitee joins by clan id.
	var clan_id := str(live().get("world", {}).get("clan_id", ""))
	for i in range(1, StressClanRules.MEMBERS):
		_slice(i).send_clan("join", { "id": clan_id })
		await get_tree().create_timer(0.6).timeout
	var full := await _until(func(): return _seen("members_4"), 6.0)
	# A dropped or rate-limited intent leaves a bot out: invite and join again for whoever is not a member yet.
	for _round in range(4):
		if full:
			break
		var member_ids: Array = live().get("world", {}).get("member_ids", [])
		for i in range(1, StressClanRules.MEMBERS):
			if member_ids.has(str(_slice(i).claimed_player_id)):
				continue
			_slice(FOUNDER).send_clan("invite", { "target": str(_slice(i).claimed_handle) })
			await get_tree().create_timer(0.6).timeout
			_slice(i).send_clan("join", { "id": clan_id })
			await get_tree().create_timer(0.6).timeout
		full = await _until(func(): return _seen("members_4"), 4.0)
	_beat("accept", "host clan has %d members" % int(live().get("world", {}).get("members", 0)), full)
	if not full:
		return _finish()
	# work: bots 0-1 dig soil, bot 2 digs a little and then builds with what it dug, and bot 3 makes a stone pick and
	# digs the Ferrite the chest chain spends, so the members' highest skills differ. Phase 274: stone, ore and soil all
	# grow Mining, so mining alone gives every member the same highest skill; placing grows Building.
	# Phase 259: each dig is timed work the host starts and times.
	# Phase 300: a dig is one brush op at the aimed point (bare hands: a 0.35 m sphere of soil, about 6 units), not the
	# column's top slab, so each bot digs its own row of fresh spots just under the ground it stands on: aimed at one
	# spot twice, or at another bot's, a dig lands in the hole and yields nothing. Phase 303: bare hands cut no rock.
	var mason := StressClanRules.MEMBERS - 2
	var digger := StressClanRules.MEMBERS - 1
	for i in range(StressClanRules.MEMBERS):
		if i != digger:
			await _hold_item(i, "StoneShovel")   # Phase 363: no bare-hands digging, a shovel in hand digs soil
			for k in range(MASON_DIGS if i == mason else SOIL_DIGS):
				await _dig_soil(i, k)
	await _dig_until_soil(mason, MASON_DIGS)
	await _dig_ferrite(digger)
	await _build_with_dug(mason)
	var differ := await _until(func(): return _seen("skills_differ"), 20.0)
	_beat("work", "host skills: %s" % JSON.stringify(live().get("world", {}).get("skills", {})), differ)
	if not differ:
		return _finish()
	# whisper: bot 0 whispers bot 1 by handle (the chat command, Phase 204).
	_slice(FOUNDER).send_chat("/msg %s hello from the clan" % str(_slice(1).claimed_handle))
	var whispered := await _until(func(): return _seen("whisper"), 10.0)
	_beat("whisper", "host chat holds a whisper line", whispered)
	# trade: bot 0 offers one of the items it holds to bot 1 for nothing; both accept.
	var held: Dictionary = {}
	var inv: Dictionary = live().get("world", {}).get("inventories", {})
	var pid0 := str((live().get("world", {}).get("member_ids", [""]) as Array)[0])
	for pid: Variant in inv.keys():
		if not held.is_empty():
			break
		for k: Variant in (inv[pid] as Dictionary).keys():
			if not str(k).begins_with("_") and int((inv[pid] as Dictionary)[k]) > 0:
				held = { str(k): 1 }
				pid0 = str(pid)
				break
	var giver := _bot_of(pid0)
	var taker := 1 if giver != 1 else 2   # never the founder: it builds with its soil next
	# Phase 331: the host refuses a request between players more than REQUEST_RANGE apart, and the work beat leaves
	# the two bots wandering apart. Both stop where they stand; the giver walks beside the taker, and back after.
	get_parent().hold_here(bots[giver])   # where each one stands now: a bare `hold` snaps it onto its anchor
	get_parent().hold_here(bots[taker])
	var giver_home := WorldPos.to_scene((bots[giver] as Dictionary)["anchor"], Vector2i.ZERO)
	var tp := WorldPos.to_scene((bots[taker] as Dictionary)["anchor"], Vector2i.ZERO)
	await _walk(giver, Vector2(tp.x + 2.0, tp.z))
	await get_tree().create_timer(0.6).timeout   # the host holds the giver's new position before the request
	# The taker dug soil to its pack cap, and the shovel (Phase 363) tipped it over: a gift it has no room for is refused.
	await _drop_ground_but(taker, "")
	var ids_before: Array = live().get("world", {}).get("trade_ids", [])
	_slice(giver).send_trade("start", { "party_b": str(_slice(taker).claimed_handle) })
	var opened := await _until(func(): return (live().get("world", {}).get("trade_ids", []) as Array).size() > ids_before.size(), 10.0)
	if opened and not held.is_empty():
		var tid := str((live().get("world", {}).get("trade_ids", []) as Array).back())
		# Phase 331: a trade is a request; the invited side accepts it to open the trade before anything is offered.
		_slice(taker).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 0 })
		await get_tree().create_timer(0.6).timeout
		_slice(giver).send_trade("propose", { "trade_id": tid, "party": "x", "give": held, "want": {} })
		await get_tree().create_timer(0.6).timeout
		_slice(taker).send_trade("propose", { "trade_id": tid, "party": "x", "give": {}, "want": {} })
		await get_tree().create_timer(0.6).timeout
		# Phase 382: the partner's offer revision each saw (the taker's offer of nothing never counts).
		_slice(giver).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 0 })
		_slice(taker).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 1 })
	var traded := await _until(func(): return _seen("trade"), 10.0)
	_beat("trade", "host completed %d trade(s); offered %s; request opened %s" % [int(live().get("world", {}).get("trades", 0)), JSON.stringify(held), str(opened)], traded)
	await _walk(giver, Vector2(giver_home.x, giver_home.z))
	# build: bot 0 builds as the clan (`/buildas clan`) and stacks soil beside the dug column.
	var builder := FOUNDER
	_slice(builder).send_chat("/buildas clan")
	await get_tree().create_timer(0.8).timeout
	var at0: Dictionary = (bots[builder] as Dictionary)["anchor"]
	await _hold_item(builder, "StoneHammer")
	for k in range(3):
		var pos := WorldPos.normalized({ "chunk": at0["chunk"], "local": (at0["local"] as Vector3) + Vector3(4.0, -0.5 + float(k) * 0.5, 0.0) })
		_slice(builder).send_edit("place", pos, Vector3.UP, "Soil")
		await get_tree().create_timer(0.4).timeout
	var built := await _until(func(): return _seen("structure"), 10.0)
	_beat("build", "host lists %d clan structure(s)" % int(live().get("world", {}).get("structures", 0)), built)
	if not built:
		return _finish()
	# chest chain (timed in the chest_clan beat): bot 3 (it holds the Ferrite) walks to the forest, chops, researches, builds a bench and a forge,
	# mills planks, smelts an ingot and crafts a Chest. Every step is a packet the host validates.
	var smith := StressClanRules.MEMBERS - 1
	var smith_pid := str(_slice(smith).claimed_player_id)
	# The smith carries too much ore to receive wood (50 kg cap): researching smithing first spends 4 Ferrite and
	# leaves the 2 one ingot needs.
	_slice(smith).send_raw({ "type": "research_intent", "tech_id": "TechBasicSmithing" })
	await _until(func(): return _tech(smith_pid, "TechBasicSmithing") == "unlocked", 45.0)
	# Trees exist on the host only in chunks a player streams in, and the clan's spawn can be treeless: the smith
	# walks to the forest the host's generator names (`forest`), then waits (up to 400 s: a two-core CI runner
	# builds chunks slowly) until the eight this chain chops are listed around it.
	(bots[smith] as Dictionary)["hold"] = true
	await _until(func(): return not (live().get("world", {}).get("forest", []) as Array).is_empty(), 10.0)
	var forest: Array = live().get("world", {}).get("forest", [])
	if forest.size() == 2:
		await _walk(smith, Vector2(float(forest[0]), float(forest[1])))
	await _until(func(): return (live().get("world", {}).get("trees", []) as Array).size() >= 8, 400.0)
	var trees: Array = live().get("world", {}).get("trees", [])
	if not trees.is_empty():
		await _walk(smith, Vector2(float((trees[0] as Array)[1]), float((trees[0] as Array)[2]) - 4.0))
	# An axe breaks after two chops (4 Thornwood): the smith chops two trees, the three clan mates chop two more each
	# and hand their wood over through the trade window until the smith holds the 12 the chain spends (carpentry 4,
	# four plank mills 8). Phase 320: three mates, not two, so one missed tree no longer starves the chest.
	await _chop(smith, trees, 0, 2)
	_trace(smith, "smith chopped")
	for k in range(3):
		var mate := k
		if _count(smith_pid, "Thornwood") >= CHAIN_THORNWOOD:
			break
		(bots[mate] as Dictionary)["hold"] = true
		if forest.size() == 2:
			await _walk(mate, Vector2(float(forest[0]), float(forest[1])))
		await _chop(mate, trees, 2 + 2 * k, 2)
		_trace(mate, "mate chopped")
		var sp := WorldPos.to_scene((bots[smith] as Dictionary)["anchor"], Vector2i.ZERO)
		await _walk(mate, Vector2(sp.x + 2.0, sp.z))
		# What the mate holds, at most what the smith still needs: a mate that missed a tree has less than 4, and a
		# gift asking for more than the giver holds is refused whole.
		var give := mini(_count(str(_slice(mate).claimed_player_id), "Thornwood"), CHAIN_THORNWOOD - _count(smith_pid, "Thornwood"))
		if give > 0:
			await _gift(mate, smith, "Thornwood", give)
	_slice(smith).send_raw({ "type": "research_intent", "tech_id": "TechBasicCarpentry" })
	await _until(func(): return _tech(smith_pid, "TechBasicCarpentry") == "unlocked", 45.0)
	# Phase 268 — a station is an item made and placed from the pack: the smith picks up loose branches and stones
	# (holding both discovers the stone-tools tech, which teaches the bench), makes the bench by hand and places it,
	# mills planks, makes the forge at the bench and places it, then smelts the ingot and makes the chest.
	_trace(smith, "carpentry research done")
	await _pick_loose(smith, { "Branch": 4, "LooseStone": 10 })
	if _count(smith_pid, "Branch") < 4 or _count(smith_pid, "LooseStone") < 10:
		await _pick_loose(smith, { "Branch": 4, "LooseStone": 10 }, "loose_home")
	_trace(smith, "loose items picked")
	await _craft(smith, "RecipeCarpentryBench", "CarpentryBench")
	await _place_station(smith, "CarpentryBench", Vector3(2.0, 0.0, 0.0))
	for rid in ["RecipeThornwoodPlank", "RecipeThornwoodPlank", "RecipeThornwoodPlank", "RecipeThornwoodPlank"]:
		_slice(smith).send_raw({ "type": "craft_intent", "recipe_id": rid })
		await get_tree().create_timer(0.8).timeout
	await _craft(smith, "RecipeForge", "Forge")
	await _place_station(smith, "Forge", Vector3(-2.0, 0.0, 0.0))
	for rid in ["RecipeFerriteIngot", "RecipeChest"]:
		_slice(smith).send_raw({ "type": "craft_intent", "recipe_id": rid })
		await get_tree().create_timer(0.8).timeout
	var out_home := WorldPos.to_scene((bots[OUTSIDER] as Dictionary)["anchor"], Vector2i.ZERO)
	var made := await _until(func(): return _count(smith_pid, "Chest") > 0, 8.0)
	var chest_ok := false
	var moved := false
	if made:
		for _try in range(2):
			_slice(smith).send_chat("/buildas clan")
			await get_tree().create_timer(1.0).timeout
		_slice(smith).send_chest("place", { "type": "chest", "ox": 0.0, "oy": 0.0, "oz": 2.0 })
		await get_tree().create_timer(1.0).timeout
		# Open, then set the mode, a few times over: on a busy host the place (or the open) can land after the 0.8 s
		# wait, and a `mode` with no chest open is refused (no_lock) and was never sent again.
		for _try in range(3):
			_slice(smith).send_chest("use", {})
			await get_tree().create_timer(0.8).timeout
			_slice(smith).send_chest("mode", { "mode": "clan" })
			chest_ok = await _until(func(): return _seen("chest_clan"), 4.0)
			if chest_ok:
				break
		_beat("chest_clan", "host lists a clan chest in access mode clan", chest_ok)
		var pack: Dictionary = live().get("world", {}).get("inventories", {}).get(smith_pid, {})
		var put_item := ""
		for k: Variant in pack.keys():
			if not str(k).begins_with("_") and str(k) != "StonePick" and int(pack[k]) > 0:   # a chest holds stacks, not a durable tool
				put_item = str(k)
				break
		if put_item != "":
			_slice(smith).send_chest("put", { "item": put_item, "qty": 1 })
		moved = put_item != "" and await _until(func(): return _seen("chest_item"), 8.0)
		_beat("chest_move", "host chest holds %s" % put_item, moved)
		# outsider: bot 4 walks to the chest and tries to open it and take from it.
		(bots[OUTSIDER] as Dictionary)["hold"] = true
		var cp := WorldPos.to_scene((bots[smith] as Dictionary)["anchor"], Vector2i.ZERO)
		# The chest went down 2 m along +Z from the smith (grid-snapped): walk to beside it, not beside the smith. A
		# goal 1 m east of the smith left the outsider up to ~3.2 m from the chest once `_walk`'s 1 m arrival slack
		# and the snap were added, past the 3 m chest reach, so the host answered `no_lock` (no chest near) instead
		# of the membership refusal the beat checks for.
		await _walk(OUTSIDER, Vector2(cp.x + 0.5, cp.z + 2.0))
		var n0: int = (live().get("refusals", []) as Array).size()
		_slice(OUTSIDER).send_chest("use", {})
		await get_tree().create_timer(0.8).timeout
		_slice(OUTSIDER).send_chest("take", { "item": put_item, "qty": 1 })
		await _until(func(): return (live().get("refusals", []) as Array).size() > n0, 6.0)
		var okey := _refusal_of(OUTSIDER, n0, "outsider_chest", "chest")
		_beat("outsider_chest", "host refused the non-member at the clan chest" if okey != "" else "no refusal seen", okey != "", okey)
	# dismantle_private: bot 3 builds one private block well outside the clan's circle, then takes it apart.
	var solo := 1
	_slice(solo).send_chat("/buildas private")
	await get_tree().create_timer(0.8).timeout
	var at3: Dictionary = (bots[solo] as Dictionary)["anchor"]
	var far := WorldPos.normalized({ "chunk": at3["chunk"], "local": (at3["local"] as Vector3) + Vector3(-1.0, -0.5, -45.0) })
	await _hold_item(solo, "StoneHammer")
	_slice(solo).send_edit("place", far, Vector3.UP, "Soil")
	var placed := await _until(func(): return _seen("private"), 8.0)
	if placed:
		var placed_at := WorldPos.normalized({ "chunk": at3["chunk"], "local": (at3["local"] as Vector3) + Vector3(-1.0, 0.0, -45.0) })
		await _work_until([solo, "block", "", placed_at], func(): _slice(solo).send_edit("mine", placed_at, Vector3.UP),
			func(): return _seen("private_gone"))
	var gone := placed and await _until(func(): return _seen("private_gone"), 8.0)
	_beat("dismantle_private", "host saw a private block placed (%s) and taken apart (%s)" % [str(placed), str(gone)], gone)
	# outsider: bot 4 (no clan) digs one soil, then tries to build on the clan's blocks.
	var out := OUTSIDER
	(bots[out] as Dictionary)["hold"] = true
	await _walk(out, Vector2(out_home.x, out_home.z))   # back beside the clan's structure after the chest beat
	var at4: Dictionary = (bots[out] as Dictionary)["anchor"]
	# Phase 370: one dig may cut less than one Soil, and a place intent with no item and no slab is no refusal of the clan's.
	await _hold_item(out, "StoneShovel")
	await _dig_until_soil(out, 1)
	var before: int = (live().get("refusals", []) as Array).size()
	await _hold_item(out, "StoneHammer")
	_slice(out).send_edit("place", WorldPos.normalized({ "chunk": at4["chunk"], "local": (at4["local"] as Vector3) + Vector3(4.0, 0.5, 0.0) }), Vector3.UP, "Soil")
	await _until(func(): return (live().get("refusals", []) as Array).size() > before, 6.0)
	var key := _refusal_of(out, before, "outsider_build", "")
	_beat("outsider_build", "host refused the non-member's block on the clan's structure" if key != "" else "no refusal seen", key != "", key)
	print("[Clan] refusals %s" % JSON.stringify(live().get("refusals", [])))
	_finish()

## Phase 300 — bot `i`'s dig number `k`: a fresh spot of its own row west of its anchor, just under the ground there
## (the anchor is the body, not the ground under it, and the ground round it is not level: a sphere aimed there that
## yields nothing is aimed again at the next depth).
func _dig_soil(i: int, k: int) -> void:
	var at: Dictionary = (bots[i] as Dictionary)["anchor"]
	var pid := str(_slice(i).claimed_player_id)
	for depth: float in SOIL_AIM_DEPTHS:
		var before := _mining(pid)
		var pos := WorldPos.normalized({ "chunk": at["chunk"], "local": (at["local"] as Vector3) + Vector3(-1.5 - SPOT_SPACING * float(k), -depth, -2.0 + SPOT_SPACING * float(i)) })
		await _hold_work([[i, "block", "", pos]])
		_slice(i).send_edit("mine", pos, Vector3.UP)
		var grew := await _until(func(): return _mining(pid) > before, 3.0)
		print("[Clan] bot %d dig %d at %.1f m down: Mining %.0f -> %.0f" % [i, k, depth, before, _mining(pid)])
		if grew:
			return

## Digs bot `i`'s row from spot `k` until its pack holds a whole Soil. A dig that grew Mining may have cut only a part of
## an item (Phase 370): the host saves the slabs but the pack shows none, and `_build_with_dug` counts by the pack.
func _dig_until_soil(i: int, k: int) -> void:
	var pid := str(_slice(i).claimed_player_id)
	for n in range(SOIL_MORE_DIGS):
		if await _until(func(): return _count(pid, "Soil") > 0, 2.0):
			return
		await _dig_soil(i, k + n)

## Phase 300/303 — the digger makes a stone pick by hand from loose items (a newcomer's first tool), walks to the
## Ferrite the host's probe found (`ferrite`) and digs it until it holds what the chest chain spends: the pack's cap
## (50 kg, Ferrite 7.2 kg a unit) holds about that much, so it drops what else a dig yields (the soil or stone round
## the vein) before the next one, as a player would (`drop_intent`).
func _dig_ferrite(i: int) -> void:
	var pid := str(_slice(i).claimed_player_id)
	(bots[i] as Dictionary)["hold"] = true
	await _pick_loose(i, { "Branch": 1, "LooseStone": 2 }, "loose_home")
	await _craft(i, "RecipeStonePick", "StonePick")
	await _hold_item(i, "StoneShovel")   # Phase 363: soil needs the shovel, rock and ore the pick; the dig loop swaps on a refusal
	var tool := "StoneShovel"
	await _until(func(): return not (live().get("world", {}).get("ferrite", []) as Array).is_empty(), 20.0)
	var f: Array = live().get("world", {}).get("ferrite", [])
	print("[Clan] digger: StonePick %d, Ferrite aim %s" % [_count(pid, "StonePick"), str(f)])
	if f.size() != 5:
		return
	var spot := WorldPos.normalized({ "chunk": Vector2i(int(f[0]), int(f[1])), "local": Vector3(float(f[2]), float(f[3]), float(f[4])) })
	var sp := WorldPos.to_scene(spot, Vector2i.ZERO)
	await _walk(i, Vector2(sp.x, sp.z + 1.5))
	for k in range(DIG_MAX):
		if _count(pid, "Ferrite") >= SMITH_FERRITE:
			break
		await _drop_ground_but(i, "Ferrite")
		# Every dig takes the exposed face over the aim: the top of the highest run whose bottom is at or below it. While
		# the aim is still buried that is the column's surface (or a cave's floor above it); once the pit passes the
		# aim it is the pit's floor, a face the host takes as the top-face hit it is. Phase 320: the first dig used to
		# aim at the buried point itself, and the host picks the tool from the face a top-face hit names (for a buried
		# y, the column's surface): soil there meant bare hands, which cut soil only, so Ferrite 16 blocks down under
		# rock was never cut and every later dig re-aimed the same buried point (no run top at or below it). A fixed
		# step down from the aim could land in the pit's air or off any face, and the host then dug nothing (8 of 40
		# main runs, on the column at (32, 44)). Picking by height, not `runs[-2]`, holds when the pit broke the surface
		# (one run left) or a natural cave splits the column below.
		var local: Vector3 = spot["local"]
		var face_y := -INF
		for r: Array in live().get("world", {}).get("ferrite_runs", []):
			if float(r[0]) <= local.y + 0.01:   # run heights are world y, which the chunk does not offset
				face_y = maxf(face_y, float(r[1]))
		if is_finite(face_y):
			local.y = face_y
		var pos := WorldPos.normalized({ "chunk": spot["chunk"], "local": local })
		var runs_before: Array = (live().get("world", {}).get("ferrite_runs", []) as Array).duplicate(true)
		await _hold_work([[i, "block", "", pos]])
		_slice(i).send_edit("mine", pos, Vector3.UP)
		# The next aim reads the runs: wait until they show this dig, so it does not aim at a face already dug away.
		var moved := await _until(func(): return _count(pid, "Ferrite") >= SMITH_FERRITE or live().get("world", {}).get("ferrite_runs", []) != runs_before, 4.0)
		if not moved:   # refused for the wrong tool in hand: swap shovel and pick
			tool = "StonePick" if tool == "StoneShovel" else "StoneShovel"
			await _hold_item(i, tool)
		print("[Clan] digger dig %d: Ferrite %d, pack %s" % [k, _count(pid, "Ferrite"), JSON.stringify(live().get("world", {}).get("inventories", {}).get(pid, {}))])

## Bot `i` drops every ground material in its pack but `keep`, and waits until the host shows them gone.
func _drop_ground_but(i: int, keep: String) -> void:
	var pid := str(_slice(i).claimed_player_id)
	var pack: Dictionary = live().get("world", {}).get("inventories", {}).get(pid, {})
	for k: Variant in pack.keys():
		if str(k) != keep and GameData.MATERIALS.has(str(k)) and int(pack[k]) > 0:
			_slice(i).send_raw({ "type": "drop_intent", "id": str(k), "qty": int(pack[k]) })
			await _until(func(): return _count(pid, str(k)) == 0, 3.0)

func _mining(pid: String) -> float:
	return float((live().get("world", {}).get("skills", {}).get(pid, {}) as Dictionary).get("Mining", 0.0))

## PR #644 review — bot `i` builds with the ground it dug, so its highest skill is Building, not Mining. It builds
## as the clan: a private block left standing would end the `dismantle_private` beat early (the probe would see
## a private structure before that beat and never see it gone). Each placed block grows Building by the fabric's
## `build` XP, more than each mined unit grows Mining, so placing what it dug puts Building on top.
func _build_with_dug(i: int) -> void:
	for _try in range(2):   # a rate-limited `/buildas` leaves the bot building private blocks
		_slice(i).send_chat("/buildas clan")
		await get_tree().create_timer(1.0).timeout
	var pid := str(_slice(i).claimed_player_id)
	var pack: Dictionary = live().get("world", {}).get("inventories", {}).get(pid, {})
	var mat := "Soil"
	var most := 0
	for k: Variant in pack.keys():
		if GameData.MATERIALS.has(str(k)) and int(pack[k]) > most:
			most = int(pack[k])
			mat = str(k)
	var at: Dictionary = (bots[i] as Dictionary)["anchor"]
	await _hold_item(i, "StoneHammer")
	# Phase 370: an item of soil lays many slabs, and the dig grew Mining by as many; posts of 20 stay under earth's one floor.
	for k in range(clampi(most * VoxelDig.slabs_per_item(mat), 2, 36)):
		var pos := WorldPos.normalized({ "chunk": at["chunk"],
			"local": (at["local"] as Vector3) + Vector3(4.0 + float(k / 20), -0.5 + float(k % 20) * 0.5, 1.0) })
		_slice(i).send_edit("place", pos, Vector3.UP, mat)
		await get_tree().create_timer(0.4).timeout

## Phase 309 — work reads the held item only: bot `i` puts `item` in the hand (the host checks the pack) and waits a beat.
func _hold_item(i: int, item: String) -> void:
	_slice(i).send_raw({ "type": "held_intent", "i": item })
	await get_tree().create_timer(0.3).timeout

## Chest-chain trace for the CI log: where a stalled run stopped, the bot's pack and its carpentry state.
func _trace(i: int, what: String) -> void:
	var pid := str(_slice(i).claimed_player_id)
	var inv: Dictionary = (live().get("world", {}).get("inventories", {}) as Dictionary).get(pid, {})
	var carp := str(((live().get("world", {}).get("techs", {}) as Dictionary).get(pid, {}) as Dictionary).get("TechBasicCarpentry", "?"))
	print("[Clan] trace bot %d: %s; pack %s; carpentry %s" % [i, what, JSON.stringify(inv), carp])

## Bot `i` walks to and chops `count` trees from `trees[first]` on.
func _chop(i: int, trees: Array, first: int, count: int) -> void:
	(bots[i] as Dictionary)["hold"] = true
	await _hold_item(i, "CarpenterAxe")
	for k in range(first, mini(first + count, trees.size())):
		var tr: Array = trees[k]
		var arrived: bool = await _walk(i, Vector2(float(tr[1]), float(tr[2]) - 3.0))
		if not arrived:
			print("[Clan] bot %d did not reach tree %s" % [i, str(tr[0])])
		var pid := str(_slice(i).claimed_player_id)
		var held := _carried(pid)
		await _work_until([i, "tree", str(tr[0]), {}],
			func(): _slice(i).send_raw({ "type": "tree_chop_intent", "tree_id": str(tr[0]) }),
			func(): return _carried(pid) > held)
		await get_tree().create_timer(0.8).timeout

## Phase 268 — bot `i` walks to the host's listed loose items (`listing`, `loose` or `loose_home`: [id, kind, x, z]) and picks up `want`
## (kind -> count) of them. Each pick is a `loose_pick_intent` the host checks against its reach.
func _pick_loose(i: int, want: Dictionary, listing: String = "loose") -> void:
	(bots[i] as Dictionary)["hold"] = true
	var pid := str(_slice(i).claimed_player_id)
	await _until(func(): return not (live().get("world", {}).get(listing, []) as Array).is_empty(), 10.0)
	var tried := {}
	for _round in range(3):
		for row: Variant in (live().get("world", {}).get(listing, []) as Array):
			var it: Array = row
			var kind := str(it[1])
			if tried.has(str(it[0])) or _count(pid, kind) >= int(want.get(kind, 0)):
				continue
			tried[str(it[0])] = true
			await _walk(i, Vector2(float(it[2]), float(it[3])))
			var before := _count(pid, kind)
			_slice(i).send_raw({ "type": "loose_pick_intent", "id": str(it[0]) })
			await _until(func(): return _count(pid, kind) > before, 3.0)
		var done := true
		for kind: String in want:
			done = done and _count(pid, kind) >= int(want[kind])
		if done:
			return
		await get_tree().create_timer(TREES_WAIT_S).timeout   # the listing refreshes

## Bot `i` crafts `recipe` and waits (a few tries) until the host shows `item` in its pack.
func _craft(i: int, recipe: String, item: String) -> void:
	var pid := str(_slice(i).claimed_player_id)
	for _try in range(3):
		if _count(pid, item) > 0:
			return
		_slice(i).send_raw({ "type": "craft_intent", "recipe_id": recipe })
		await _until(func(): return _count(pid, item) > 0, 4.0)

## Bot `i` places the station `item` at `offset` from its body (`station_intent` "place"), and waits until the host
## shows the item spent.
func _place_station(i: int, item: String, offset: Vector3) -> void:
	var pid := str(_slice(i).claimed_player_id)
	for _try in range(3):
		if _count(pid, item) <= 0:
			return
		_slice(i).send_raw({ "type": "station_intent", "action": "place",
			"args": { "item": item, "ox": offset.x, "oy": offset.y, "oz": offset.z, "rot": 0 } })
		await _until(func(): return _count(pid, item) <= 0, 4.0)

## Phase 259 — hold timed work for each job `[bot, kind, tree_id, exact]` (one job per bot): start it on the host, wait
## for every answer, then for the longest duration the host gave (plus a margin). The completions are the caller's.
func _hold_work(jobs: Array) -> void:
	for j: Array in jobs:
		_slice(int(j[0])).send_work_start(str(j[1]), str(j[2]), j[3])
	var answered := func() -> bool:
		for j: Array in jobs:
			if float(_slice(int(j[0])).work_duration) <= 0.0:
				return false
		return true
	await _until(answered, 6.0)
	var longest := 0.0
	for j: Array in jobs:
		longest = maxf(longest, _slice(int(j[0])).work_duration)
	await get_tree().create_timer(longest + 0.4).timeout

## Phase 259 — hold `job` and send its completion (`complete`) until `done` reads true, up to three tries: the host
## cancels work on a hit, and a creature at the forest edge can hit a bot mid-hold.
func _work_until(job: Array, complete: Callable, done: Callable) -> bool:
	for _try in range(3):
		await _hold_work([job])
		complete.call()
		if await _until(done, 4.0):
			return true
	return false

## `giver` hands `qty` of `item` to `taker` through the trade window (start, accept as the invited side, propose, propose, accept, accept).
func _gift(giver: int, taker: int, item: String, qty: int) -> void:
	var before: Array = live().get("world", {}).get("trade_ids", [])
	_slice(giver).send_trade("start", { "party_b": str(_slice(taker).claimed_handle) })
	await _until(func(): return (live().get("world", {}).get("trade_ids", []) as Array).size() > before.size(), 10.0)
	var ids: Array = live().get("world", {}).get("trade_ids", [])
	if ids.is_empty():
		return
	var tid := str(ids.back())
	_slice(taker).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 0 })   # Phase 331: the invited side opens the trade
	await get_tree().create_timer(0.6).timeout
	_slice(giver).send_trade("propose", { "trade_id": tid, "party": "x", "give": { item: qty }, "want": {} })
	await get_tree().create_timer(0.6).timeout
	_slice(taker).send_trade("propose", { "trade_id": tid, "party": "x", "give": {}, "want": {} })
	await get_tree().create_timer(0.6).timeout
	# Phase 382: the partner's offer revision each saw (the taker's offer of nothing never counts).
	_slice(giver).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 0 })
	_slice(taker).send_trade("accept", { "trade_id": tid, "party": "x", "seen_rev": 1 })
	await get_tree().create_timer(1.0).timeout

## Walk bot `i` (held on its anchor) to ground point `goal` (x, z in metres) at 4 m/s, under the host's foot cap,
## one step at a time. Returns true if it arrived (within 1 m), false when WALK_MAX_S ran out first.
func _walk(i: int, goal: Vector2) -> bool:
	var bot: Dictionary = bots[i]
	for _step in range(int(WALK_MAX_S / WALK_STEP_S)):
		var anchor: Dictionary = bot["anchor"]
		var here := WorldPos.to_scene(anchor, Vector2i.ZERO)
		var d := goal - Vector2(here.x, here.z)
		if d.length() < 1.0:
			return true
		var step := d.normalized() * minf(WALK_STEP_M, d.length())
		var local: Vector3 = anchor["local"]
		bot["anchor"] = WorldPos.normalized({ "chunk": anchor["chunk"], "local": Vector3(local.x + step.x, local.y, local.z + step.y) })
		await get_tree().create_timer(WALK_STEP_S).timeout
	return false

## The host's refusal of bot `i` since refusal index `from` for `beat`: a membership key from
## `StressClanRules.REFUSAL_KEYS` when the host gave one, else the last key it gave (which fails the beat's
## verdict). `kind_prefix` keeps only refusals of that kind ("chest" for chest intents, "" for any).
func _refusal_of(i: int, from: int, beat: String, kind_prefix: String) -> String:
	var want: Array = StressClanRules.REFUSAL_KEYS.get(beat, [])
	var last := ""
	for r: Variant in (live().get("refusals", []) as Array).slice(from):
		var d: Dictionary = r
		if str(d.get("who", "")) != str(_slice(i).claimed_player_id) or not str(d.get("kind", "")).begins_with(kind_prefix):
			continue
		var key := str(d.get("key", ""))
		if want.has(key):
			return key
		last = key
	return last

## The host's research status of `tech` for `pid` ("" before it is known).
func _tech(pid: String, tech: String) -> String:
	var techs: Dictionary = live().get("world", {}).get("techs", {})
	return str((techs.get(pid, {}) as Dictionary).get(tech, ""))

func _count(pid: String, item: String) -> int:
	var inv: Dictionary = live().get("world", {}).get("inventories", {})
	return int((inv.get(pid, {}) as Dictionary).get(item, 0))

## Items `pid` carries on the host, all kinds together (a chop adds wood).
func _carried(pid: String) -> int:
	var n := 0
	var bag: Dictionary = (live().get("world", {}).get("inventories", {}) as Dictionary).get(pid, {})
	for k: Variant in bag:
		n += int(bag[k])
	return n

## The bot index whose host-bound player id is `pid`.
func _bot_of(pid: String) -> int:
	for i in range(bots.size()):
		if str(_slice(i).claimed_player_id) == pid:
			return i
	return 0

func _finish() -> void:
	var f := FileAccess.open(out_path, FileAccess.WRITE) if out_path != "" else null
	if f != null:
		f.store_string(JSON.stringify({ "beats": beats, "admin": admin }))
		f.close()
	done = true
