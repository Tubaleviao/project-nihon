extends RefCounted
## Phase 186 — the playtest bot's `tutorial` step (split out of playtest_bot.gd, Phase 404): what the earlier steps never
## do, done the player's way, then the session's events replayed against the tutorial. `bot` is the PlaytestBot; its
## inputs, waits and records stay on it.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
const TutorialRules := preload("res://src/tutorial/tutorial_rules.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const _DigPit := preload("res://src/tests/playtest_dig_pit.gd")
const Tower := preload("res://src/tests/playtest_tower.gd")

var bot: Node
var STEP_TIMEOUT_SECS: float

func _init(playtest_bot: Node) -> void:
	bot = playtest_bot
	STEP_TIMEOUT_SECS = Tower._const(bot, "STEP_TIMEOUT_SECS")

## Phase 186 — the tutorial ran beside the session. The windows the earlier steps did not open are opened with the
## player's own windows keys' targets, then the events the tutorial saw are replayed: the moving, gathering,
## first-tools, first-stations, shelter (Phase 402) and first-hunt chapters must all complete. The screenshot shows a card.
const TUTORIAL_CHAPTERS := ["moving", "gathering", "first_tools", "first_stations", "shelter", "first_hunt"]

## Hold the right button over the middle of the view and drag: the camera orbits as a player's look does.
func _look_around() -> void:
	var at: Vector2 = bot.get_viewport().get_visible_rect().size * 0.5
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	press.position = at
	Input.parse_input_event(press)
	for _i in 10:   # 400 px: about 46°, past the tutorial's 30°
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(40.0, 0.0)
		motion.position = at
		Input.parse_input_event(motion)
	var release := press.duplicate()
	release.pressed = false
	Input.parse_input_event(release)

## What can stop a jump, read when the bot presses Space (`PlayerSlice._move` / `jump_requested`).
func _jump_state() -> Dictionary:
	var p = bot._root._player
	return {
		"grounded": p.is_grounded(), "alive": p._alive, "flying": p.flying, "swimming": p._swimming_now(),
		"keys_live": p.keys_live(), "frozen": p._world_input_frozen, "ground_hold": p.ground_hold,
		"vel_y": snappedf(p.get_velocity().y, 0.01),
	}

## Phase 262 — the loose items the tutorial's tool steps need (a branch and a loose stone), picked with the T key
## the player presses, the body set down beside each first.
const LOOSE_SEARCH_M := 48.0
## An item within this of a station is not picked by the bot: the station is the aimed target there (reach 3 m + the item and body spread).
const STATION_CLEAR_M := 8.0
## The stone tools the tutorial's first-tools and first-hunt chapters craft, by recipe.
const BARE_HANDS_RECIPES := ["RecipeStoneAxe", "RecipeStonePick", "RecipeStoneShovel", "RecipeStoneKnife"]
## Phase 290 — holding budgets from the new speeds: soil down to the marked rock, and the rock's stone-pick time + slack.
const DIG_TO_ROCK_BUDGET_S := 5.0
const ROCK_BUDGET_SLACK := 1.5

## Pick up the nearest loose item of `kind` within LOOSE_SEARCH_M with the key bound to `interact` (Phase 279, 311); true once the pack holds one more.
func _pick_loose(kind: String) -> bool:
	var loose: Node = bot._root._loose
	var at: Vector3 = loose.local_position.call()
	var best: Dictionary = {}
	# Phase 311/318: E acts on the aimed target, and a station within reach of the item is a target that opens its window
	# (which then owns the input): only items clear of every placed station are picked.
	var stations: Array = bot._root._player.station_slice.get_all_stations()
	for it in loose.items_near(Vector2(at.x, at.z), LOOSE_SEARCH_M):
		var near_station := false
		for st in stations:
			var sp: Variant = (st as Dictionary).get("position", null)
			if sp is Vector3 and Vector2((sp as Vector3).x, (sp as Vector3).z).distance_to(it["xz"]) < STATION_CLEAR_M:
				near_station = true
		if near_station:
			continue
		if str(it["kind"]) == kind and (best.is_empty() or (it["xz"] as Vector2).distance_to(Vector2(at.x, at.z)) < (best["xz"] as Vector2).distance_to(Vector2(at.x, at.z))):
			best = it
	if best.is_empty():
		return false
	var xz: Vector2 = best["xz"]
	var m := WorldPos.CHUNK_METERS
	var chunk := Vector2i(floori(xz.x / m), floori(xz.y / m))
	bot._teleport_to(chunk, Vector3(xz.x - float(chunk.x) * m, 0.0, xz.y - float(chunk.y) * m))
	await bot._until(func(): return false, 1.0)   # the body settles
	var before: int = bot._root._inventory.get_item_count(kind)
	var pick_key := InputLabels.action_keycode(InputLabels.INTERACT)
	# Phase 318: branches lie beside trees, so another loose item can be the prompt's target (the aim picks it); each
	# press takes that one, and the next press reaches the item of `kind`.
	for _try in 6:
		bot._key(pick_key, true)
		bot._key(pick_key, false)
		if await bot._until(func(): return bot._root._inventory.get_item_count(kind) > before, 1.0):
			return true
	return false

func _bare_hands_tools() -> String:
	var picked := {}
	for kind in [StoneTools.BRANCH, StoneTools.LOOSE_STONE]:
		picked[kind] = await _pick_loose(kind)
	if not picked[StoneTools.BRANCH] or not picked[StoneTools.LOOSE_STONE]:
		return "no %s picked up within %d m" % [str(picked), int(LOOSE_SEARCH_M)]
	# The rest of the branches and stones the four tools take (the step's deadline has no room to walk to each).
	bot._root._inventory.add_item(StoneTools.BRANCH, 5)
	bot._root._inventory.add_item(StoneTools.LOOSE_STONE, 5)
	bot._root._crafting.set_skill("Carpentry", "novice")
	bot._root._ui.open_window("crafting")
	for rid in BARE_HANDS_RECIPES:
		var n: int = bot._crafted.size()
		GameBus.craft_requested.emit(rid)
		if not await bot._until(func(): return bot._crafted.size() > n, 5.0) or not bool(bot._crafted.back().get("success", false)):
			return "%s: %s" % [rid, str(bot._crafted.back().get("reason", "")) if bot._crafted.size() > n else "no craft_resolved"]
	bot._root._ui.close_window("crafting")
	# Phase 290 — where the `mine_stone` marker points, dig the soil, then mine the rock (Ferrite or a Phase 360 stone boulder), top face by top face.
	await bot._settle_unharmed()
	var had := [bot._root._inventory.get_item_count("Soil"), bot._root._inventory.get_item_count("Ferrite")]
	await bot._until(func(): return bot._root._tutorial_wiring.marker != null, 20.0)   # the marker search runs a few microseconds a frame
	var spot: Dictionary = TutorialMarker.spot_for("mine_stone", bot._root._tutorial_wiring.marker, TutorialMarker.tile_of(bot._root._player.get_world_pos()), bot._root._voxel, TutorialRules.steps())
	if spot.is_empty(): return "no mine_stone marker within reach of %s (marker %s, step %s, search %s)" % [str(bot._root._player.get_world_pos()), str(bot._root._tutorial_wiring.marker), str(bot._root._tutorial_wiring._marker_step), str(bot._root._tutorial_wiring._search)]
	var tile: Vector2i = spot["tile"]
	var stand: Dictionary = TutorialMarker.tile_world_pos(tile, 0.0)
	bot._teleport_to(stand["chunk"], stand["local"])
	await bot._until(func(): return bot._root._chunk_manager.is_chunk_built(stand["chunk"]), STEP_TIMEOUT_SECS)   # `bot._hold_work` heals
	var runs: Array = bot._root._voxel.get_runs_at_tile(tile)
	var here := TutorialMarker.tile_world_pos(tile, float((runs[-1] as Dictionary)["top"]))   # the marked boulder or surface rock: one stone-pick hold
	_DigPit.hold(bot, "StonePick")
	var n: int = bot._mined.size()
	var held: float = await bot._hold_work("block", "", TutorialMarker.to_vector(here), false, here)
	GameBus.block_mine_requested.emit(TutorialMarker.to_vector(here), Vector3.UP, "", here)
	await bot._until(func(): return bot._mined.size() > n, 4.0)
	# 303: the pick's brush takes a metre of ground round the rock, so the rock goes first and the soil `dig` wants (one Soil, from the surface, with the shovel) after, on what is left of the ground.
	_DigPit.hold(bot, "StoneShovel")
	var soil_secs: float = await _DigPit.surface_soil(bot, tile + Vector2i(8, 0), int(had[0]))
	var rocks: Array = bot._mined.slice(n).filter(func(m: Array) -> bool: return TutorialMarker.is_rock(str(m[0])))
	var rock_budget := WorkTime.seconds(str(rocks[0][0]) if not rocks.is_empty() else "Ferrite", "mine", "StonePick") + ROCK_BUDGET_SLACK
	if rocks.is_empty() or held < 0.0 or held > rock_budget or soil_secs >= DIG_TO_ROCK_BUDGET_S or bot._root._inventory.get_item_count("Soil") <= int(had[0]):
		bot._root._inventory.consume_items(_DigPit.leftovers(bot._root._inventory))   # a failed mine must not hold the pack at its cap
		return "marked rock at %s: held %s s (budgets: soil < %.1f s, rock <= %.1f s), mined %s; target %s" % [str(tile), str(held), DIG_TO_ROCK_BUDGET_S, rock_budget, str(bot._mined.slice(n)), str(bot._root._voxel.work_target(TutorialMarker.to_vector(here), Vector3.UP, here))]
	print("[Playtest] bare hands: picked a branch and a stone, lashed %d tools, mined marked rock %.1f m from the search in %s s; %.1f s of the step left" % [BARE_HANDS_RECIPES.size(), float(spot.get("distance", 0.0)), str(held), float(bot._step_deadline_ms - Time.get_ticks_msec()) * 0.001])
	# The pack has a weight cap and the rest of the step adds research materials and ingots: what the bare-hands
	# work left behind (ore, soil, spare loose items, the used stone tools; the knife stays for the harvest) goes.
	# The tutorial reads what the pack gained a frame later (`TutorialWiring._scan_pack`): let it see the ore first.
	await bot._until(func(): return false, 0.3)
	bot._root._inventory.consume_items(_DigPit.leftovers(bot._root._inventory))
	return ""

## Craft `rid` where the body stands; "" once the host resolved it successfully, else why not.
func _craft_now(rid: String) -> String:
	var n: int = bot._crafted.size()
	GameBus.craft_requested.emit(rid)
	if not await bot._until(func(): return bot._crafted.size() > n, 5.0):
		return "%s: no craft_resolved" % rid
	if not bool(bot._crafted.back().get("success", false)):
		return "%s: %s" % [rid, str(bot._crafted.back().get("reason", ""))]
	return ""

## Phase 268 — a carpentry bench lashed by hand and a forge built at the bench the craft step placed, as items.
func _craft_stations() -> String:
	bot._root._inventory.add_item(StoneTools.BRANCH, 4)
	bot._root._inventory.add_item(StoneTools.LOOSE_STONE, 2)
	bot._root._crafting.set_skill("Carpentry", "novice")
	var why: String = await _craft_now("RecipeCarpentryBench")
	if why != "":
		return why
	var bench := ""
	for p in bot._placed:
		if str(p[1]) == "carpentry bench":
			bench = str(p[0])
	if bench == "" or not await bot._reach_station("carpentry bench", bench):
		return "no carpentry bench in reach for the forge"
	bot._root._inventory.add_item(StoneTools.LOOSE_STONE, 8)
	bot._root._inventory.add_item("ThornwoodPlank", 2)
	bot._root._crafting.set_skill("Smithing", "novice")
	why = await _craft_now("RecipeForge")
	if why != "":
		return why
	await bot._until(func(): return false, 0.3)   # the tutorial reads the craft a frame later
	var made := {}
	for item in ["CarpentryBench", "Forge"]:
		if bot._root._inventory.get_item_count(item) > 0:
			made[item] = bot._root._inventory.get_item_count(item)
	bot._root._inventory.consume_items(made)
	return ""

## Phase 404 — the chest right after the forge, the player's way: made by hand from planks and an ingot, placed from the
## hotbar, opened with the interact key, then something put in. "" when it worked, else why not.
const CHEST_ITEM := "Thornwood"
func _chest_steps() -> String:
	bot._root._inventory.add_item("ThornwoodPlank", 8)
	bot._root._inventory.add_item("FerriteIngot", 1)
	bot._root._crafting.set_skill("Carpentry", "novice")
	var why: String = await _craft_now("RecipeChest")
	if why != "":
		return why
	var stood: int = bot._placed.size()
	if await bot._place_walking("chest", 4) == 0:
		return "chest refused (%s)" % bot._place_refusal
	var id := ""
	for p: Array in bot._placed.slice(stood):
		if str(p[1]) == "chest":
			id = str(p[0])
	if id == "":
		return "no chest among the placed stations"
	bot._root._inventory.add_item(CHEST_ITEM, 2)
	# E acts on what is nearest the middle of the view, and other stations stand here and the fight step can leave a
	# carcass: from each side in turn, look round until the chest is the target, and only then press. A loose item lying
	# at the chest is picked up first, as a player's first press would.
	var press := func() -> void:
		bot._key(InputLabels.action_keycode(InputLabels.INTERACT), true)
		bot._key(InputLabels.action_keycode(InputLabels.INTERACT), false)
	var is_target := func() -> bool: return str(bot._root._player._interact.target.get("id", "")) == id
	var opened: bool = false
	for side: Vector2 in [Vector2(1.2, 0), Vector2(-1.2, 0), Vector2(0, 1.2), Vector2(0, -1.2)]:
		_stand_beside(id, side)
		await bot._until(func(): return false, 1.0)   # the body settles
		bot._root._ui.clear_window_focus()
		for _turn in 8:
			if await bot._until(is_target, 0.3):
				break
			if str(bot._root._player._interact.target.get("kind", "")) in ["loose", "pickup"]:
				press.call()
				if await bot._until(is_target, 1.0):
					break
			bot._root._player._pivot.global_rotation.y += PI * 0.25
		if not is_target.call():
			continue
		press.call()
		opened = await bot._until(func() -> bool: return str(bot._root._chests.open_of("")) == id, 1.0)
		if opened:
			break
	if not opened:
		return "the interact key did not open the chest (target %s, chest at %s, body at %s, state %s)" % [str(bot._root._player._interact.target),
			str(bot._root._station.get_station(id).get("position", null)), str(bot._player_pos()), str(_jump_state())]
	var said: String = bot._root._ui._m1.quick_put(CHEST_ITEM, 2)
	await bot._until(func() -> bool: return int(bot._root._chests.items_of(id).get(CHEST_ITEM, 0)) == 2, 2.0)
	var held: int = int(bot._root._chests.items_of(id).get(CHEST_ITEM, 0))
	bot._root._ui.close_window("chest")
	return "" if held == 2 else "put %s, the chest holds %d" % [said, held]

## Phase 402 — the shelter chapter: a bed and a hammer made by hand, then the rest in `playtest_shelter.gd`.
func _shelter_steps() -> String:
	bot._root._inventory.add_item("ThornwoodPlank", 6)
	bot._root._inventory.add_item(StoneTools.BRANCH, 1)
	bot._root._inventory.add_item(StoneTools.LOOSE_STONE, 1)
	bot._root._crafting.set_skill("Carpentry", "novice")
	for rid in ["RecipeBed", "RecipeStoneHammer"]:
		var why: String = await _craft_now(rid)
		if why != "":
			return why
	await bot._until(func(): return false, 0.3)   # the tutorial reads the crafts a frame later
	return await preload("res://src/tests/playtest_shelter.gd").new(bot).run()

## Stand the player `side` metres from station `id`, inside the interact key's reach, looking at it.
func _stand_beside(id: String, side: Vector2) -> void:
	var at: Vector3 = bot._root._station.get_station(id)["position"]
	var m := WorldPos.CHUNK_METERS
	var spot := Vector2(at.x, at.z) + side
	var chunk := Vector2i(floori(spot.x / m), floori(spot.y / m))
	bot._teleport_to(chunk, Vector3(spot.x - float(chunk.x) * m, 0.0, spot.y - float(chunk.y) * m))
	bot._root._player._pivot.global_rotation.y = atan2(side.x, side.y)

func run() -> Array:
	var wiring = bot._root._tutorial_wiring
	if wiring.slice == null:
		return [false, "no tutorial slice"]
	# What the earlier steps never do, done the player's way: a jump, a look around with the right button held,
	# smithing researched and a pick crafted at the place step's forge.
	# A jump starts only on the frame Space goes down with the body on the floor. On the GDScript fallback the
	# body was still settling after the fight step, the one press fell on an airborne frame and `jump` stayed
	# open: wait for the floor before each press and press again until the slice has a `jumped` event.
	var jumped := func() -> bool:
		for ev in wiring.slice.history:
			if str(ev["kind"]) == "jumped":
				return true
		return false
	# Wait for everything `_move` needs to start a jump, not just the floor: in CI's fallback run the player had
	# died and respawned during the session, and a dead body (or one held for its ground after the respawn
	# teleport) never runs `_move` although `is_on_floor()` still reads true.
	var jump_ready := func() -> bool:
		var s := _jump_state()
		return s["grounded"] and s["alive"] and s["keys_live"] and not (s["flying"] or s["swimming"] or s["frozen"] or s["ground_hold"])
	# PR #630: with timed work (Phase 259) the mine and gather steps hold for seconds beside the spawn's wolf pack;
	# the body was downed, respawned at chunk (0, 0) beside another pack and downed again at every press, so the
	# jump loop ate the step's deadline and research had 6 s left. A downed body is let respawn, then healed and
	# the creatures round it removed (the walk step's way), before each press too.
	await bot._settle_unharmed()
	var jump_tries: Array = []
	for _try in 5:
		if not bot._root._player.is_alive():
			await bot._settle_unharmed()
		# A body left leaning on a trunk, a station or a steep bank is held there with no floor under it, and cannot jump:
		# it turns and walks off, as a player does.
		if not await bot._until(jump_ready, 4.0):
			bot._root._player._pivot.global_rotation.y += PI * 0.5
			bot._key(KEY_W, true)
			await bot._until(func(): return false, 1.0)
			bot._key(KEY_W, false)
			await bot._until(jump_ready, 4.0)
		jump_tries.append(_jump_state())
		bot._key(KEY_SPACE, true)
		await bot._until(jumped, 0.3)
		bot._key(KEY_SPACE, false)
		if jumped.call():
			break
		await bot._until(func(): return false, 0.2)
	if not jumped.call():
		print("[Playtest] tutorial jump never started; player state at each press: %s" % [jump_tries])
	_look_around()
	await bot._until(func(): return false, 0.2)
	# Phase 262 — from bare hands: pick a branch and a loose stone off the ground, lash the stone tools, dig soil
	# and mine the rock under it.
	var bare: String = await _bare_hands_tools()
	if bare != "":
		return [false, "bare hands: %s" % bare]
	var tech: String = await bot._unlock("TechBasicSmithing")
	if tech != "":
		return [false, "research: %s" % tech]
	# Phase 268 — the tutorial's first-stations chapter counts a bench and a forge crafted as items, not only placed
	# (the place and craft steps set down stations from the pack): make one of each, the bench by hand and the forge
	# at the bench, then drop them from the pack (its weight cap) as the bare-hands leftovers were.
	var stations: String = await _craft_stations()
	if stations != "":
		return [false, "stations: %s" % stations]
	var forge := ""
	for p in bot._placed:
		if str(p[1]) == "forge":
			forge = str(p[0])
	if forge == "" or not await bot._reach_station("forge", forge):
		return [false, "no forge in reach for the pick"]
	bot._root._inventory.add_item("FerriteIngot", 2)
	bot._root._inventory.add_item("ThornwoodPlank", 1)
	bot._root._crafting.set_skill("Smithing", "novice")
	var crafted: int = bot._crafted.size()
	GameBus.craft_requested.emit("RecipeFerritePick")
	if not await bot._until(func(): return bot._crafted.size() > crafted, STEP_TIMEOUT_SECS) or not bool(bot._crafted.back().get("success", false)):
		return [false, "pick craft: %s" % (str(bot._crafted.back().get("reason", "")) if bot._crafted.size() > crafted else "no craft_resolved")]
	var chest: String = await _chest_steps()
	if chest != "":
		return [false, "chest: %s" % chest]
	var shelter: String = await _shelter_steps()
	if shelter != "":
		return [false, "shelter: %s" % shelter]
	var ui: Node = bot._root._ui
	for w in ["controls", "inventory", "technology", "crafting"]:
		ui.open_window(w)
	ui.hotbar.assign(0, "Thornwood")   # a box filled by hand, as a drag from the pack does
	# The fight step wounds the sturdiest creature and harvests a carcass but never kills it (1989 hp); the death of
	# a creature the player killed arrives on the same bus signal a real kill uses.
	GameBus.creature_died.emit("playtest_target", bot._root._player.get_position(), bot._root._registry.local_player_id, Vector3.ZERO)
	await bot._until(func(): return false, 0.3)
	for w in ["controls", "inventory", "technology", "crafting"]:
		ui.close_window(w)
	var done: Array = wiring.Rules.replay(wiring.slice.history, wiring.slice.steps())
	var state := { "enabled": true, "done": done, "dismissed": [] }
	var missing := []
	for c in TUTORIAL_CHAPTERS:
		if not wiring.Rules.chapter_done(state, c, wiring.slice.steps()):
			missing.append(c)
	var kinds := {}
	for ev in wiring.slice.history:
		kinds[str(ev["kind"])] = int(kinds.get(str(ev["kind"]), 0)) + 1
	print("[Playtest] tutorial events: ", kinds)
	var open_steps := []
	for s in wiring.slice.steps():
		if TUTORIAL_CHAPTERS.has(str(s["chapter"])) and not done.has(str(s["id"])):
			open_steps.append(str(s["id"]))
	wiring.slice.restart()   # a card to photograph: the session starts the tutorial over
	await bot._until(func(): return wiring.card != null and wiring.card.visible, 1.0)
	var ok: bool = missing.is_empty() and wiring.card != null and wiring.card.visible
	return [ok, "%d steps completed by the session; chapters missing: %s; open steps: %s" % [done.size(), str(missing), str(open_steps)]]
