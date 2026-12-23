extends RefCounted
## Phase 300 — the playtest bot's `mine` step digs a pit with a stone shovel: a brush dig moves a shovelful, so a
## pit 1 m deep and 1.5 m across takes a handful of holds, not hundreds. The first hold is the step's own (it
## shoots the work bar); `run` makes the rest, re-aiming at the pit's edges until it is wide enough and at its
## bottom until it is deep enough, and reports what the runs hold.

const StoneTools := preload("res://src/world/stone_tools.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
const MAX_HOLDS := 6
const MIN_HOLDS := 5   # one stone-shovel hold can already make the pit; the edit-to-visible gate needs several edits to judge
const MIN_DEPTH := 1.0
const MIN_WIDTH := 1.5
const STEP := 0.5   # a tile
## Where the next hold aims, as tile offsets from the pit's centre (a hold at the centre digs deeper).
const EDGES := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]

## Metres the centre column is below the original surface `y0`.
static func depth(voxel: Node, c: Vector2, y0: float) -> float:
	return y0 - float(voxel.get_voxel_height_at(c))

## The widest run of dug tiles along either axis through the centre, in metres (a tile counts when its top is at
## least a step under the original surface).
static func width(voxel: Node, c: Vector2, y0: float) -> float:
	var best := 0.0
	for axis in [Vector2(1, 0), Vector2(0, 1)]:
		var n := 0
		for dir in [1.0, -1.0]:
			for k in range(0 if dir > 0.0 else 1, 8):
				if y0 - float(voxel.get_voxel_height_at(c + axis * dir * STEP * float(k))) < 0.125 - 1.0e-4:
					break
				n += 1
		best = maxf(best, float(n) * STEP)
	return best

## Holds 2.. of the pit (`holds` already made). Returns `{ holds, depth, width, ok }`. The yield is handed back to
## `before` (the shovel stays) ahead of each hold: one shovelful can fill the pack, and a dig with no room is refused.
static func run(bot: Node, c: Vector2, y0: float, holds: int, before: Dictionary) -> Dictionary:
	var voxel: Node = bot._root._voxel
	var keep := before.duplicate()
	keep["StoneShovel"] = bot._root._inventory.get_item_count("StoneShovel")
	var edge := 0
	while holds < MIN_HOLDS or (holds < MAX_HOLDS and (depth(voxel, c, y0) < MIN_DEPTH or width(voxel, c, y0) < MIN_WIDTH)):
		var at := c
		if width(voxel, c, y0) < MIN_WIDTH or depth(voxel, c, y0) >= MIN_DEPTH:
			at = c + EDGES[edge % EDGES.size()] * STEP
			edge += 1
		var spot := Vector3(at.x, float(voxel.get_voxel_height_at(at)) - 0.1, at.y)
		hand_back(bot._root._inventory, keep)
		var n: int = bot._mined.size()
		await bot._hold_work("block", "", spot)
		GameBus.block_mine_requested.emit(spot, Vector3.UP, "", {})
		await bot._until(func(): return bot._mined.size() > n, 4.0)
		await bot.get_tree().process_frame
		holds += 1
	var d := depth(voxel, c, y0)
	var w := width(voxel, c, y0)
	return { "holds": holds, "depth": d, "width": w, "ok": d >= MIN_DEPTH and w >= MIN_WIDTH and holds <= MAX_HOLDS }

## The pit moves a few hundred units of ground and the shovel was lent: take back everything the pack gained since
## `before`, so the later steps (gather, craft, place) start from the pack they always had, under its carry limit.
static func hand_back(inventory: Node, before: Dictionary) -> void:
	var extra: Dictionary = {}
	var now: Dictionary = inventory.get_contents()
	for item in now:
		var n: int = int(now[item]) - int(before.get(item, 0))
		if n > 0:
			extra[item] = n
	if not extra.is_empty():
		inventory.consume_items(extra)

## What the tutorial's bare-hands work left in the pack (ore, boulder stone, soil, spare loose items, the used stone tools; the
## knife stays for the harvest), as a `consume_items` map. Dropped on a failed dig too: a brush dig fills the pack
## with soil, and a pack at its weight cap makes `add_item` refuse the later steps' waystones and blocks.
static func leftovers(inventory: Node) -> Dictionary:
	var out := {}
	for item in ["Ferrite", "Ashite", "Lumenfite", "Soil", StoneTools.BRANCH, StoneTools.LOOSE_STONE, "StoneAxe", "StonePick", "StoneShovel"]:   # Phase 360: the ring's stone boulders bank Ashite (Lumenfite in the twilight grove)
		if inventory.get_item_count(item) > 0:
			out[item] = inventory.get_item_count(item)
	return out

## Runs `mine` (a mine intent) with the brush off: one slab of one column, as `net_harness`'s `slab_mine` does. The
## tower step levels its footprint column by column, and a round brush would cut the neighbours too.
static func slab(voxel: Node, mine: Callable) -> void:
	var was: bool = voxel._edit.brush_enabled
	voxel._edit.brush_enabled = false
	mine.call()
	voxel._edit.brush_enabled = was

## Phase 303 — the `mine_stone` marker points at surface rock, so no soil lies over it, yet the tutorial's `dig` step
## wants one Soil: unless the pack already holds more than `had` Soil, one shovel hold by `bot` on the nearest tile
## round `centre` (within 2 m) whose surface block is Soil. The seconds held, 0.0 when no hold was made or answered.
static func surface_soil(bot: Node, centre: Vector2i, had: int, tries: int = 3) -> float:
	if bot._root._inventory.get_item_count("Soil") > had:
		return 0.0
	# The pick's brush banks several rock (Ferrite, or the stone of a Phase 360 stone boulder) and the pack sits at its
	# weight cap: let the tutorial see the rock first, then hand most of it back so the Soil fits.
	var pack: Node = bot._root._inventory
	if pack.get_current_weight() > pack.get_max_weight() - 4.0:
		var spare := {}
		for rock in ["Ferrite", "Ashite", "Lumenfite"]:
			if pack.get_item_count(rock) > 1:
				spare[rock] = pack.get_item_count(rock) - 1
		if not spare.is_empty():
			await bot._until(func(): return false, 0.3)
			pack.consume_items(spare)
	var yield_fn := func(t: Vector2i, sp: Dictionary) -> Dictionary: return bot._root._voxel.natural_yield(t, sp)
	for r in range(0, 5):
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var t := centre + Vector2i(dx, dz)
				var runs: Array = bot._root._voxel.get_runs_at_tile(t)
				if TutorialMarker.depth_of(t, runs, "Soil", 1, yield_fn) != 1:
					continue
				var here := TutorialMarker.tile_world_pos(t, float((runs[-1] as Dictionary)["top"]))
				var n: int = bot._mined.size()
				var secs: float = await bot._hold_work("block", "", TutorialMarker.to_vector(here), false, here)
				GameBus.block_mine_requested.emit(TutorialMarker.to_vector(here), Vector3.UP, "", here)
				await bot._until(func(): return bot._mined.size() > n, 4.0)
				# Phase 370: a hold on a slope may cut less than one item; the rest of it is dug beside it.
				if tries > 1 and pack.get_item_count("Soil") <= had:
					return maxf(secs, 0.0) + await surface_soil(bot, t + Vector2i(3, 0), had, tries - 1)
				return maxf(secs, 0.0)
	return 0.0

## Phase 309 — work reads the held item, and the hotbar re-announces its selected box whenever that box's item changes
## (a craft or a pickup refills it), which would put the bot's tool back in the pack. So the bot puts `item` into the
## selected box (the hotbar then holds it for good) and tells the host it is in hand.
static func hold(bot: Node, item: String) -> void:
	var ui: Variant = bot._root._ui
	var bar: Variant = ui.hotbar if ui != null else null
	if bar != null and bar.has_method("assign"):
		bar.assign(int(bar.selected), item)
	GameBus.held_item_intent.emit(item, "")
