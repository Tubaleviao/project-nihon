extends RefCounted
## Mine/place/settle edit authority, moved out of `VoxelSlice` verbatim (Phase 154).
## `s` is the owning slice; every moved method keeps a forwarder on the slice.

const Gathered := preload("res://src/chat/gathered.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const EditRemesh := preload("res://src/terrain/edit_remesh.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const BouldersRules := preload("res://src/terrain/boulders_rules.gd")
const ToolRefusal := preload("res://src/core/tool_refusal.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const VoxelShape := preload("res://src/terrain/voxel_shape.gd")
const VoxelRunsRef := preload("res://src/terrain/voxel_runs.gd")
const RoadLaying := preload("res://src/roads/road_laying.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")

var s: Node
## Phase 300 — the brush dig (`VoxelDig`). Off (the default of a bare slice, which the tests build), every dig is the
## single slab; `GameRoot` turns it on for the real game, host and client alike.
var _dig: RefCounted
## Phase 301 — fill, flatten and smooth (`VoxelShape`), under the same `brush_enabled` switch as the dig.
var _shape: RefCounted
## Phase 235 — laying a road (`RoadLaying`): the shovel's `pave` work, beside the ground ops.
var _roads: RefCounted
var brush_enabled := false
## Phase 301 — tile key -> filled spans while a brush op classifies its cells (`fill_spans_of`), else null.
var _fill_memo: Variant = null

## Phase 303: false lets bare hands take natural rock (a fixture of tests about something else than tools).
var pick_only := true
## Phase 363: false lets bare hands (or a pick) dig soil. The unit suite starts every slice with it off
## (`shovel_only_default`), so only the tests about the rule turn it on; the game never changes it.
static var shovel_only_default := true
var shovel_only := shovel_only_default

func _init(slice: Node) -> void:
	s = slice
	_dig = VoxelDig.new(slice, self)
	_shape = VoxelShape.new(slice, self, _dig)
	_roads = RoadLaying.new(slice, self)

func mine_block(world_pos: Vector3, normal: Vector3 = Vector3.UP, player_id: String = "", exact: Dictionary = {}) -> Dictionary:
	var aim := boulder_aim(world_pos, normal, exact)   # Phase 368: a hit on a boulder's drawn edge is the boulder
	world_pos = aim["position"]
	exact = aim["exact"]
	# Phase 325 — land the actor may not dig and a block they may not take apart are refused before anything else (the
	# work hold was refused for them up front; this covers a hold the land changed under, and the host's own player).
	var why := dig_refusal(player_id, world_pos, normal, exact)
	if why == "newcomer_ground" or why == "foreign_circle" or why == "no_permission":
		if not s._is_remote_actor(player_id):
			GameBus.system_message.emit("work.refused.%s" % why, [], player_id)
		return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id, "reason": why }
	# Phase 300 — a dig with a brush of at least the fabric's minimum radius is one brush op; the single slab below
	# is its smallest case (and the only way to take a placed block).
	if brush_enabled:
		var brush: Dictionary = _dig.plan(world_pos, normal, player_id, exact)
		if not brush.is_empty():
			var dug: Dictionary = _dig.dig(brush, world_pos, normal, player_id)
			if not bool(dug.get("no_cut", false)):
				return dug
			# Phase 325 — a brush that cuts nothing takes the slab the hold was timed for.
	# Resolve the span BEFORE spending tool durability, so a blocked mine never
	# consumes the held pick (the repo's standing atomic-refusal rule).
	var probe = s._resolve_edit_tile("mine", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	if TerrainSlice.in_closed_site(probe["xz"]):   # Phase 238: a closed site is reserved ocean, never edited
		return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id }
	var span = s._mine_span(s.get_runs_at_tile(tile), world_pos, normal)
	if span.is_empty():
		return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id }

	# The ACTOR's own pack: the durability spent and the yield credited are the
	# acting player's, which for a remote mine is the peer the intent came from.
	var inventory = s.inventory_for(player_id)
	var pick = s._held_pick(inventory)
	var axe := _held_axe(inventory) if pick == "" else ""

	# Phase 205 — whose block this is, decided before anything is spent: free ground, the owner taking it
	# apart, or someone else's hit on it (damage, or destruction at zero durability). A natural span is
	# nobody's, whatever the index still says about it.
	var plan: Dictionary = { "verdict": "free" }
	if s.structures != null and str(span["material"]) != "":
		plan = s.structures.plan_mine(player_id, tile, float(span["bottom"]), float(span["top"]), _method_of(pick, axe))
	var verdict := str(plan["verdict"])
	if verdict == "refused":
		return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id }

	# Phase 43 — a NATURAL span yields what the ore field holds there: a live vein's
	# material and per-slice quantity (capped by what is left of its reserve), else the
	# biome's host rock, one unit. Resolved BEFORE the remove is appended, because the
	# depth it reads is the span's, measured from the tile's natural surface. Pure, so it is
	# read before any wear is spent (Phase 260: the yield decides whether a shovel digs it).
	var material := str(span["material"])
	var quantity := 1
	var vein: Dictionary = {}
	var host_rock := false
	var natural := material == ""
	if natural:
		var yielded = s.natural_yield(tile, span)
		material = str(yielded["material"])
		quantity = int(yielded["quantity"])
		vein = yielded["vein"]
		host_rock = bool(yielded.get("host", false))
		# Phase 303: bare hands and a shovel do not take rock or ore. Phase 363: only a shovel digs soil.
		var missing_tool := tool_refusal(true, material, inventory)
		if missing_tool != "":
			if not s._is_remote_actor(player_id):
				GameBus.system_message.emit(ToolRefusal.notice_key(missing_tool), [], player_id)
			return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id }

	# Tool durability: mining consumes the held pick. A broken pick blocks the
	# mine; bare-handed (no pick) mining is still allowed. A hit on someone else's
	# block with an axe (no pick held) wears that axe instead. Phase 260 — natural
	# ground the table digs (soil, sand) wears a held shovel instead of the pick, the
	# tool `WorkHost` timed it with.
	var tool: String = pick if pick != "" else (axe if verdict == "damage" or verdict == "destroy" else "")
	var verb := "mine" if tool == pick else "chop"
	if natural and WorkTime.action_for_material(material) == "dig":
		var shovel := _held_shovel(inventory)
		if shovel != "":
			tool = shovel
			verb = "dig"
	if tool != "" and inventory != null and inventory.has_method("use_item"):
		if not inventory.use_item(tool, verb):
			return { "success": false, "material": "", "quantity": 0, "position": world_pos, "player_id": player_id }

	# A hit that leaves the block standing changes no ground: the owners are told, peers in range see it.
	if verdict == "damage":
		s.structures.commit_mine(plan)
		s._push_inventory(player_id)   # the pick wore
		GameBus.block_damaged.emit(world_pos, float(plan["fraction"]))
		return { "success": false, "damaged": true, "fraction": float(plan["fraction"]), "material": str(plan["material"]),
			"quantity": 0, "position": world_pos, "player_id": player_id }

	if not natural and verdict == "dismantle":
		quantity = int(plan["quantity"])   # the share the block's durability and the dismantler's skill allow
	elif not natural and verdict == "destroy":
		quantity = 0   # a destroyer gets nothing (`StructureDurability.destroyerGets`)
	# Phase 370: one soil slab is worked ground even when it completes no item.
	var part_item := vein.is_empty() and quantity > 0 and VoxelDig.unit_cells(material) > 1.0
	var bank: Dictionary = {}
	if vein.is_empty():
		bank = _dig.bank_plan(player_id, material, quantity)   # Phase 370: a slab of soil is part of an item
		quantity = int(bank["qty"])
	s._append_edit(tile, { "op": "remove", "bottom": span["bottom"], "top": span["top"] })
	if verdict == "dismantle" or verdict == "destroy":
		s.structures.commit_mine(plan)
	elif natural and s.structures != null:
		s.structures.drop_span(tile, float(span["bottom"]), float(span["top"]))
	s._mark_dirty(tile)
	s._settle_note(tile)
	if not vein.is_empty():
		s._record_depletion(vein, quantity)
		s._mark_dirty(vein["anchor"])
	s._rebuild_chunk_at_tile(tile, _edit_level(player_id))   # Phase 263: ahead of streaming

	var banked := false
	if quantity > 0 and inventory != null and inventory.has_method("add_item"):
		# The ground is dug either way; a yield the pack cannot hold is lost, and the local
		# player is told rather than left wondering where it went.
		banked = inventory.add_item(material, quantity)
		if not banked and not s._is_remote_actor(player_id):
			GameBus.inventory_full.emit()
		# Phase 260 — natural host rock sometimes knocks a loose stone loose: the input of the stone tools
		# never runs out where there is rock. A pack too full for it simply leaves it.
		var stone: bool = banked and host_rock and StoneTools.loose_stone_at(tile, float(span["bottom"]))
		var stone_kept: bool = stone and inventory.add_item(StoneTools.LOOSE_STONE, 1)
		if natural:   # Phase 372: a block taken apart is not gathered
			var got := { material: quantity if banked else 0 }
			var dropped := { material: 0 if banked else quantity }
			if stone:
				(got if stone_kept else dropped)[StoneTools.LOOSE_STONE] = 1
			Gathered.tell(player_id, "dig", got, dropped)
	s._push_inventory(player_id)
	# Phase 370: kept after the pack is sent; a full pack keeps the slabs saved before.
	if not bank.is_empty() and (quantity <= 0 or banked):
		_dig.keep_remainder(player_id, material, float(bank["remainder"]))

	var pos = Vector3(world_pos.x, float(span["top"]), world_pos.z)
	if quantity > 0:
		GameBus.block_mined.emit(material, quantity, pos)
	# Phase 124 — only a natural yield that reached the pack counts as gathering; a
	# placed block mined back would otherwise be a research-point farm.
	var worked := quantity if banked else 0
	if part_item and (quantity > 0 or VoxelDig.has_room(inventory, material)):
		worked = VoxelDig.slabs_worked(material, 1, quantity, worked)
	if natural and worked > 0:
		GameBus.resource_gathered.emit(player_id, material, worked)
	# Phase 207 — work grows the worker's skill: a gathered natural yield by its material's family, once per
	# unit banked, a dismantled block as dismantling (a destroyed one grows nothing). A block its own placer
	# takes apart again is an undo: the build XP it earned comes back off and no dismantle XP is granted, so
	# placing and dismantling one block over and over grows nothing (as Phase 124 keeps a placed block mined
	# back from counting as gathering).
	if s.is_authoritative:
		if natural:
			if worked > 0:
				WorkSkills.grant(s.player_registry, player_id, WorkSkills.gather_row(material), worked)
		elif verdict == "dismantle":
			var worker := str(plan.get("player_id", player_id))
			if worker != "" and str(plan.get("placed_by", "")) == worker:
				WorkSkills.revoke(s.player_registry, worker, WorkSkills.row("build"))
			else:
				WorkSkills.grant(s.player_registry, worker, WorkSkills.row("dismantle"))
	# Phase 138 — the span top, the same height `has_edit_near_at` judges on a reload, so live and reload agree.
	GameBus.block_edit_resolved.emit(tile, float(span["top"]))
	GameBus.block_span_edited.emit(tile, float(span["bottom"]), float(span["top"]))   # #913 review
	GameBus.block_edit_span.emit(tile, float(span["bottom"]), float(span["top"]))   # PR #648 review: echoed to a predicting client
	GameBus.block_changed.emit("mine", world_pos, normal, material)
	return { "success": true, "material": material, "quantity": quantity, "position": pos, "player_id": player_id,
		"destroyed": verdict == "destroy" }

## Phase 43 — what mining a NATURAL span of `tile` yields, off the ore field:
## `{ material, quantity, vein }`. Inside a LIVE vein it is the vein's material and its
## per-slice `quantity`, capped by the reserve still left; anywhere else the biome's ground,
## one unit, with `vein` empty. Pure — the depletion it implies is recorded by the caller
## (`_record_depletion`).
##
## Phase 49 — the ground is layered: a slice within the biome's `topsoilDepth` yields that
## biome's fabric `soilMaterial` (Grass/Moss/Ash/Void ground alike), and only below it the
## biome's host rock. The surface-material → soil-material mapping is a BIOME field, so no
## GDScript branch decides which cover becomes which soil (issue #111).
func _natural_yield(tile: Vector2i, span: Dictionary) -> Dictionary:
	# Phase 301 — filled ground is the material that was filled in, whatever depth it lies at.
	var spans := fill_spans_of(tile)
	if not spans.is_empty():
		var fill := VoxelRunsRef.fill_in(spans, minf(float(span["bottom"]) + s.STEP_HEIGHT * 0.5, (float(span["bottom"]) + float(span["top"])) * 0.5))
		if fill != "":
			return { "material": fill, "quantity": 1, "vein": {}, "fill": fill }
	var xz = Vector2(tile.x * s.TILE_SIZE + s.TILE_SIZE * 0.5, tile.y * s.TILE_SIZE + s.TILE_SIZE * 0.5)
	var depth = s._run_depth(span, s._base_top_for_tile(tile))
	var vein = s._live_vein_at(xz, depth, s._world_seed(), s._vein_taken, {})
	if vein.is_empty():
		var biome = s._biome_at(xz)
		# The soil is the one the surface draws: the tile's BLENDED biome (Phase 64).
		var shown_name: String = s.shown_biome_at(xz)
		var b: Variant = GameData.BIOMES.get(shown_name, null)
		var topsoil: Variant = b.get("topsoilDepth") if b != null else null
		if b != null and topsoil != null:   # Phase 303: rocky mountains have no soil at their surface
			topsoil = BouldersRules.topsoil_depth_at(shown_name, float(s._base_top_for_tile(tile)), float(topsoil), xz)
		if b != null and b.get("soilMaterial") != null \
				and depth < float(topsoil if topsoil != null else 0.0):
			return { "material": str(b.get("soilMaterial")), "quantity": 1, "vein": {} }
		return { "material": s.OreField.host_material(biome), "quantity": 1, "vein": {}, "host": true }
	var take = mini(int(vein["quantity"]), s.OreField.remaining(vein, s._vein_taken))
	return { "material": str(vein["material"]), "quantity": take, "vein": vein }

## Phase 301 — the filled spans of `tile`'s log (`VoxelRuns.fill_spans`), replayed once per tile while a brush op
## classifies its cells (`begin_fill_memo` / `end_fill_memo` round the op: no log is written in between).
func fill_spans_of(tile: Vector2i) -> Array:
	var key: String = s._tile_key(tile)
	if _fill_memo != null and (_fill_memo as Dictionary).has(key):
		return _fill_memo[key]
	var ops: Array = s._edits.get(key, [])
	var spans: Array = [] if ops.is_empty() else VoxelRunsRef.fill_spans(ops)
	if _fill_memo != null:
		_fill_memo[key] = spans
	return spans

## Start memoising `fill_spans_of`; true when this call started it (it then ends it).
func begin_fill_memo() -> bool:
	if _fill_memo != null:
		return false
	_fill_memo = {}
	return true

func end_fill_memo(started: bool) -> void:
	if started:
		_fill_memo = null

## Record `take` more units mined out of `vein`, as ONE fact per vein on the edit path.
##
## The record is a `{ "op": "deplete", "vein": id, "taken": n }` op on the vein's ANCHOR
## tile (the tile its blob centre sits in), REPLACED in place on every mine — never appended
## — so a vein costs one op however many swings it took, and the save does not grow with
## every click. Riding the tile op log is what makes it persist and travel for free: the
## per-chunk manifest saves it, the join/re-scope snapshot carries it, and `apply_edits`
## re-derives `_vein_taken` from it. Depletion is per VEIN, not per tile: depleting tile by
## tile would turn a blob into a checkerboard.
##
## When the vein runs out, every chunk its blob can touch is rebuilt, so its tint and its
## surface markers give way to host rock.
func _record_depletion(vein: Dictionary, take: int) -> void:
	if take <= 0:
		return
	var id := str(vein["id"])
	var taken = int(s._vein_taken.get(id, 0)) + take
	s._vein_taken[id] = taken
	var key = s._tile_key(vein["anchor"])
	var ops: Array = (s._edits.get(key, []) as Array).duplicate()
	var replaced := false
	for i in range(ops.size()):
		var op: Dictionary = ops[i]
		if str(op.get("op", "")) == "deplete" and str(op.get("vein", "")) == id:
			ops[i] = { "op": "deplete", "vein": id, "taken": taken }
			replaced = true
			break
	if not replaced:
		ops.append({ "op": "deplete", "vein": id, "taken": taken })
	var anchor_chunk = s._chunk_key(s._tile_to_chunk(vein["anchor"]))
	if not s._edits_by_chunk.has(anchor_chunk):
		s._partial_chunks[anchor_chunk] = true
	s._set_edit_ops(key, ops)
	if not s.OreField.is_live(vein, s._vein_taken):
		s._rebuild_vein_chunks(vein)

## Rebuild every chunk a vein's blob can reach — its bounding box, widened by the blob's
## noise margin — by the same route an edit takes (`_rebuild_chunk`).
func _rebuild_vein_chunks(vein: Dictionary) -> void:
	var center: Vector3 = vein["center"]
	var reach = float(vein["radius"]) * (1.0 + s.OreField.SHAPE_NOISE) + 1.0
	var seen: Dictionary = {}
	for corner in [Vector2(-reach, -reach), Vector2(reach, -reach), Vector2(-reach, reach), Vector2(reach, reach)]:
		var tile := Vector2i(floori(center.x + corner.x), floori(center.z + corner.y))
		var chunk = s._tile_to_chunk(tile)
		var ckey = s._chunk_key(chunk)
		if seen.has(ckey):
			continue
		seen[ckey] = true
		s._rebuild_chunk(chunk)

## The vein a depletion id names, re-derived from the field (the id IS its cell), or `{}`
## for an id that does not parse or names an empty cell.
func _vein_from_id(id: String) -> Dictionary:
	var parts := id.split(",")
	if parts.size() != 3:
		return {}
	var cell := Vector3i(int(parts[0]), int(parts[1]), int(parts[2]))
	var vein = s.OreField.vein_in_cell(s._world_seed(), cell)
	return vein if not vein.is_empty() and str(vein["id"]) == id else {}

## Add one STEP_HEIGHT of the selected material on the column under world_pos.
## Consumes the material from the inventory. Returns true on success; false if no
## material is selected, the cell is already solid, or the build cap is reached.
##
## Phase 42 review — `material` is the ACTOR's selection and `player_id` the actor:
## `""` for either means "this machine's own" (its `_place_material`, its pack), and
## the host re-emits a client's intent with the identity bound to that connection
## plus the material the client named. Two rules keep a client-declared material
## from granting anything: it must be a real fabric material, and the debit lands on
## the actor's own pack — so a peer can only ever place what it actually holds. Both
## are checked BEFORE the debit and the edit (the atomic-refusal rule).
func place_block(world_pos: Vector3, normal: Vector3, material: String = "", player_id: String = "", exact: Dictionary = {}) -> bool:
	# `_place_material` is THIS machine's selection, so only the local actor may fall back
	# to it: a remote actor that named no material (a client with nothing selected) must
	# not place whatever the host happens to have selected.
	if material == "" and s._is_remote_actor(player_id):
		return false
	var chosen = material if material != "" else s._place_material
	if chosen == "" or not GameData.MATERIALS.has(chosen):
		return false

	# The placement is validated BEFORE anything is spent, so a refused placement
	# leaves no side effect to roll back.
	var probe = s._resolve_edit_tile("place", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	if TerrainSlice.in_closed_site(probe["xz"]):   # Phase 238
		return false
	# Phase 261 — nothing is built on a newcomer ground's centre, so a spawn is never walled in.
	if s.terrain_slice != null and s.terrain_slice.has_method("get_world_seed") \
			and NewcomerGrounds.in_claim_zone(int(s.terrain_slice.get_world_seed()), (probe["xz"] as Vector2).x, (probe["xz"] as Vector2).y):
		GameBus.structure_resolved.emit(player_id, "place", false, "newcomer_ground")
		return false
	var runs: Array = s.get_runs_at_tile(tile)
	var span = s._place_span(runs, world_pos, normal)
	if span.is_empty():
		return false
	# Phase 205 — a block placed against a structure the actor may not edit is refused; otherwise it joins the
	# touching structure its builder's mode names, or starts one.
	var plan: Dictionary = {}
	if s.structures != null:
		# Phase 212 — whether the host's own column is solid right under the block: what holds it up is read from
		# the world and the index, never from the message.
		var supported: bool = s.VoxelRuns.runs_cover_y(runs, float(span["bottom"]) - s.STEP_HEIGHT * 0.5)
		plan = s.structures.plan_place(player_id, tile, float(span["bottom"]), normal, chosen, supported,
			_unindexed_ground_mm(tile, runs, float(span["bottom"])))
		if str(plan["verdict"]) == "refused":
			# Phase 206 — the builder is told why (a keyed line), not left with a block that never appears.
			GameBus.structure_resolved.emit(str(plan.get("player_id", player_id)), "place", false, str(plan["reason"]))
			return false

	var inventory = s.inventory_for(player_id)
	# Phase 260 — a builder holds an item that can do the fabric's build work (a hammer) to place a block; a station
	# (a bench) is placed through the station path and needs none. Holding it does not wear it. (Phase 296: by work.)
	var needed := build_work()
	if needed != "" and inventory != null and inventory.has_method("held_for_work") and str(inventory.held_for_work(needed)) == "":
		GameBus.structure_resolved.emit(str(plan.get("player_id", player_id)), "place", false, "%s_required" % needed)
		return false
	if inventory != null and inventory.has_method("drop_item"):
		var cost: Dictionary = _dig.place_cost(player_id, chosen)   # Phase 370: a slab of soil costs its share of an item
		var need := int(cost["need"])
		if need > 0 and inventory.has_method("get_item_count") and int(inventory.get_item_count(chosen)) < need:
			return false
		# The rest of the item is credited before it leaves the pack, so its hotbar box stays.
		var before: Dictionary = _dig._remainders_of(player_id)
		_dig.keep_remainder(player_id, chosen, float(cost["remainder"]))
		if need > 0 and not inventory.drop_item(chosen, need):
			_dig._store_remainders(player_id, before)
			return false

	s._append_edit(tile, { "op": "add", "bottom": span["bottom"], "top": span["top"], "material": chosen })
	if s.structures != null:
		s.structures.commit_place(plan)
	s._mark_dirty(tile)
	s._settle_note(tile)
	s._rebuild_chunk_at_tile(tile, _edit_level(player_id))   # Phase 263: ahead of streaming
	s._push_inventory(player_id)

	var pos := Vector3(probe["xz"].x, float(span["top"]), probe["xz"].y)
	if s.is_authoritative:
		WorkSkills.grant(s.player_registry, str(plan.get("player_id", player_id)), WorkSkills.row("build"))   # Phase 207
	GameBus.block_placed.emit(chosen, pos)
	GameBus.block_edit_resolved.emit(tile, float(span["top"]))
	GameBus.block_span_edited.emit(tile, float(span["bottom"]), float(span["top"]))   # #913 review
	GameBus.block_edit_span.emit(tile, float(span["bottom"]), float(span["top"]))
	GameBus.block_changed.emit("place", world_pos, normal, chosen)
	return true

## Phase 303 — the host lays the fabric minimum of boulders round a newcomer's spawn: natural-ground fills (Phase 360: round domes of stone, blocky Ferrite)
## (`fill` edits of the biome's plain stone, `BouldersRules.stone_material`, Ferrite for the ore share), at most `STEP_HEIGHT` steps over each column's natural
## ground. Idempotent (a column that already holds any edit is left alone, so re-laying after a crash is a no-op) and
## bounded by the plan's size. Columns (tiles) that already hold any edit (dug, built, flattened) are skipped, so near
## built-up spawn ground the laid count can fall below the newcomer `minCount`. Returns the boulders laid.
func lay_newcomer_boulders(centre: Vector2, player_id: String) -> int:
	if s.terrain_slice == null:
		return 0
	var biome: String = s.terrain_slice.get_biome_at(centre)
	return lay_boulders(BouldersRules.newcomer_plan(int(s.terrain_slice.get_world_seed()), player_id, centre, BouldersRules.stone_material(biome), BouldersRules.row(biome)))

## Phase 303 — set by the host's root: `(chunk, record)` stores a record (`ChunkManager.update_record`).
var record_writer: Callable = Callable()

## #774 — chunks whose boulders are laid but whose `o` mark waits for the edits to be saved: record key -> { canon, keys }.
var _laid_pending: Dictionary = {}

## Phase 303 — a freshly recorded chunk (record `o` == 0) gets its biome's boulders once, then its record says so.
## A chunk recorded before boulders (no `o`) never changes. Host only; `ChunkManager._spawn_chunk_contents` calls it once the chunk is built and recorded, before creatures and trees stand on it.
## #774 — the `o` = 1 mark is written by `release_laid_marks` once the chunks the boulders touched are saved, never before.
func lay_chunk_boulders(chunk: Vector2i) -> void:
	if not record_writer.is_valid() and s.chunk_manager != null and s.chunk_manager.has_method("update_record"):
		record_writer = s.chunk_manager.update_record   # the record says the boulders are laid
	if not s.is_authoritative or s.terrain_slice == null or not record_writer.is_valid():
		return
	var canon := TerrainSlice.wrap_chunk(chunk)
	if _laid_pending.has(ChunkRecords.key_of(canon)):
		return   # laid this session, mark still waiting for the save
	var rec := ChunkRecords.get_record(canon)
	if rec.is_empty() or int(rec.get("o", 1)) != 0:
		return
	var extent: float = float(s.CHUNK_SIZE) * s.TILE_SIZE
	var biome := str(rec["b"])
	var dirty: Dictionary = {}
	lay_boulders(BouldersRules.chunk_plan(int(s.terrain_slice.get_world_seed()), canon, Vector2(chunk) * extent, extent, BouldersRules.stone_material(biome), BouldersRules.row(biome)), dirty)   # Phase 360: stone is the fabric's host stone
	if dirty.is_empty():
		_write_laid_mark(canon)   # nothing was added, so nothing can be lost
		return
	_laid_pending[ChunkRecords.key_of(canon)] = { "canon": canon, "keys": dirty.keys() }

## #774 — write the `o` = 1 mark of every laid chunk whose boulder edits are saved (no touched chunk is dirty or being written). Called every frame by `ChunkManager`; empty is a no-op.
func release_laid_marks() -> void:
	if _laid_pending.is_empty() or not record_writer.is_valid():
		return
	for k in _laid_pending.keys():
		var p: Dictionary = _laid_pending[k]
		var settled := true
		for ck in p["keys"]:
			if s._dirty_chunks.has(ck) or s._inflight_chunks.has(ck):
				settled = false
				break
		if settled:
			_write_laid_mark(p["canon"])
			_laid_pending.erase(k)

## Store `canon`'s CURRENT record (trees may have changed it since) with `o` = 1.
func _write_laid_mark(canon: Vector2i) -> void:
	var cur := ChunkRecords.get_record(canon)
	if cur.is_empty():
		return
	var done := cur.duplicate()
	done["o"] = 1
	record_writer.call(canon, done)

## `lay_newcomer_boulders`' placement: the planned boulders as fill edits. Returns the boulders that changed a column.
## `dirty_out` collects the keys of the chunks it dirtied.
func lay_boulders(plan: Array, dirty_out: Dictionary = {}) -> int:
	var laid := 0
	var chunks: Dictionary = {}
	for b: Dictionary in plan:
		var r: float = BouldersRules.reach(b)   # Phase 360: a blocky boulder's corners reach past its radius
		var c: Vector2 = b["xz"]
		var t0: Vector2i = s._world_to_tile(c - Vector2(r, r))
		var t1: Vector2i = s._world_to_tile(c + Vector2(r, r))
		var any := false
		for tz in range(t0.y, t1.y + 1):
			for tx in range(t0.x, t1.x + 1):
				var tile := Vector2i(tx, tz)
				var off := Vector2((float(tx) + 0.5) * s.TILE_SIZE, (float(tz) + 0.5) * s.TILE_SIZE) - c
				# Phase 360: the kind's shape (a round dome for stone, blocky and jagged for ore); the middle tile always holds rock
				var steps := BouldersRules.profile_steps(b, off, tile, tile == s._world_to_tile(c), s.STEP_HEIGHT)
				if steps <= 0 or not (s._edits.get(s._tile_key(tile), []) as Array).is_empty():
					continue   # #808: a tile with any edit (a laid or mined boulder, a dig) is never laid on again, so a re-lay after a crash before the `o` mark is a no-op
				var bottom := _natural_ground(s.get_runs_at_tile(tile))
				_append_edit(tile, { "op": "add", "bottom": bottom, "top": bottom + steps * s.STEP_HEIGHT, "material": "", "fill": str(b["material"]) })
				s._mark_dirty(tile)
				dirty_out[s._chunk_key(s._tile_to_chunk(tile))] = true
				for chunk: Vector2i in s._touched_chunks(tile):
					chunks[chunk] = true
				any = true
		if any:
			laid += 1
	for chunk: Vector2i in chunks:
		s._rebuild_chunk(chunk)
	return laid

## Phase 198 — the host builds a finished settlement structure: no pack is debited (the project took its
## materials) and no claim guard asks. Phase 212 — every block goes at its exact height, `dy` blocks above the
## natural ground of its column (the top of its highest natural run, so a block floating over the site or a
## ledge built there does not lift the wall; a lintel stays over an open doorway, and courses follow uneven
## ground), and the whole batch is one pass. The blocks of a column that touch each other are one edit
## (`add` over the whole span), synced as one `block_changed("fill")` (see `_apply_edit`), and each column's log
## is compacted once at the end; each touched chunk is rebuilt once. `cells` is `[{ exact: {chunk, local}, dy: int }]`
## (only x and z of the exact point count). Returns the blocks placed: a cell already solid, past the build cap,
## or malformed is left out. `placed_out`, when given, gets `{ tile, mm, base }` per block placed (its bottom and
## its column's ground, in mm), so the structure index can record them.
func place_structure_blocks(cells: Array, material: String, placed_out: Array = []) -> int:
	if not GameData.MATERIALS.has(material):
		return 0
	var ground: Dictionary = {}
	var spans: Dictionary = {}   # tile -> [bottom, ...] of the blocks placed in it
	var placed := 0
	for c: Variant in cells:
		if not (c is Dictionary) or not (c.get("exact", null) is Dictionary) or not (c.get("dy", null) is int):
			continue
		var exact: Dictionary = c["exact"]
		if not (exact.get("chunk", null) is Vector2i) or not (exact.get("local", null) is Vector3):
			continue
		var tile: Vector2i = s._resolve_edit_tile("place", Vector3.ZERO, Vector3.UP, exact)["tile"]
		if not ground.has(tile):
			ground[tile] = _natural_ground(s.get_runs_at_tile(tile))
		var bottom: float = float(ground[tile]) + float(maxi(0, int(c["dy"]))) * s.STEP_HEIGHT
		# A side fill aimed at the cell's middle from its -x face: `_place_span` takes exactly that step. The
		# batch's own blocks are not in the runs yet, and no two of them share a cell (one `dy` per course).
		var pos := Vector3(float(tile.x) * s.TILE_SIZE, bottom + s.STEP_HEIGHT * 0.5, (float(tile.y) + 0.5) * s.TILE_SIZE)
		var span = s._place_span(s.get_runs_at_tile(tile), pos, Vector3.RIGHT)
		if span.is_empty() or (spans.get(tile, []) as Array).has(float(span["bottom"])):
			continue
		if not spans.has(tile):
			spans[tile] = []
		spans[tile].append(float(span["bottom"]))
		placed += 1
		placed_out.append({ "tile": tile, "mm": roundi(float(span["bottom"]) * 1000.0), "base": roundi(float(ground[tile]) * 1000.0) })
	var chunks: Dictionary = {}
	for tile: Vector2i in spans:
		for run: Vector2 in _merge_steps(spans[tile]):
			_append_edit(tile, { "op": "add", "bottom": run.x, "top": run.y, "material": material }, false)
			GameBus.block_span_edited.emit(tile, run.x, run.y)   # #913 review
			GameBus.block_changed.emit("fill", Vector3((float(tile.x) + 0.5) * s.TILE_SIZE, run.x, (float(tile.y) + 0.5) * s.TILE_SIZE),
				Vector3(1.0, run.y - run.x, 0.0), material)
		_compact_if_long(tile)
		s._mark_dirty(tile)
		s._settle_note(tile)
		for chunk: Vector2i in s._touched_chunks(tile):
			chunks[chunk] = true
		GameBus.block_edit_resolved.emit(tile, s.column_top_at_tile(tile))
	for chunk: Vector2i in chunks:
		s._rebuild_chunk(chunk)
	return placed

## Phase 212 — for a block at [`bottom`, +STEP] in `tile`, held by no natural ground (none under it, none beside or
## over it at its height): the top of its column's natural ground in mm, where the floors of whatever placed
## blocks hold it are counted from. Else a value above any bottom (the index, or the ground, decides).
func _unindexed_ground_mm(tile: Vector2i, runs: Array, bottom: float) -> int:
	var mid: float = bottom + s.STEP_HEIGHT * 0.5
	if _natural_at(runs, mid - s.STEP_HEIGHT) or _natural_at(runs, mid + s.STEP_HEIGHT):
		return 1 << 40
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if _natural_at(s.get_runs_at_tile(tile + d), mid):
			return 1 << 40
	return roundi(_natural_ground(runs) * 1000.0)

## Whether natural ground (a run with no material) holds height `y` in `runs`.
func _natural_at(runs: Array, y: float) -> bool:
	for run: Dictionary in runs:
		if y >= float(run["bottom"]) and y < float(run["top"]):
			return str(run.get("material", "")) == ""
	return false

## The top of the highest natural run of a column (placed blocks are named runs; natural ground has no
## material), else its top, else bedrock.
func _natural_ground(runs: Array) -> float:
	for i in range(runs.size() - 1, -1, -1):
		if str(runs[i].get("material", "")) == "":
			return float(runs[i]["top"])
	return float(runs[-1]["top"]) if not runs.is_empty() else s.BEDROCK_DEPTH

## Step bottoms (any order) as the runs of touching steps they make: `[Vector2(bottom, top), ...]`, lowest first.
func _merge_steps(bottoms: Array) -> Array:
	var sorted := bottoms.duplicate()
	sorted.sort()
	var out: Array = []
	for b: float in sorted:
		if not out.is_empty() and absf(out[-1].y - b) < s.STEP_HEIGHT * 0.25:
			out[-1].y = b + s.STEP_HEIGHT
		else:
			out.append(Vector2(b, b + s.STEP_HEIGHT))
	return out

## Phase 205 — the host removes one structure block worn to nothing (`StructureSlice.tick`): no pack is
## credited. It is aimed as a side hit at the block's middle, so the clients' `block_changed` replay resolves
## the same span from the same math.
func remove_structure_block(tile: Vector2i, bottom: float, _top: float) -> void:
	var pos := Vector3((float(tile.x) + 1.0) * s.TILE_SIZE, bottom + s.STEP_HEIGHT * 0.5, (float(tile.y) + 0.5) * s.TILE_SIZE)
	var normal := Vector3(1.0, 0.0, 0.0)
	var span = s._mine_span(s.get_runs_at_tile(tile), pos, normal)
	if span.is_empty() or str(span["material"]) == "":
		return
	s._append_edit(tile, { "op": "remove", "bottom": span["bottom"], "top": span["top"] })
	s._mark_dirty(tile)
	s._settle_note(tile)
	s._rebuild_chunk_at_tile(tile)
	GameBus.block_edit_resolved.emit(tile, float(span["top"]))
	GameBus.block_span_edited.emit(tile, float(span["bottom"]), float(span["top"]))   # #913 review
	GameBus.block_changed.emit("mine", pos, normal, str(span["material"]))

## Phase 205 — the destruction method (`StructureDurability.methods`) a hit is: the held pick, else the held
## axe (which then wears, see `mine_block`), else bare hands.
func _method_of(pick: String, axe: String) -> String:
	if pick != "":
		return "pick"
	if axe != "":
		return "axe"
	return "hand"

## Resolve the target tile for a block edit from the hit position + face normal.
## A side-face hit lands on the boundary between two columns, so we step along
## the normal: back for mining (into the block aimed at), forward for placing
## (into the adjacent empty cell). Pure — performs no mutation.
##
## Phase 91 — with `exact` (a `{chunk, local}` record of the same point) the arithmetic runs on
## doubles from the exact chunk, so the tile is right however far from the origin the edit is.
func _resolve_edit_tile(action: String, position: Vector3, normal: Vector3, exact: Dictionary = {}) -> Dictionary:
	var x: float = position.x
	var z: float = position.z
	if exact.has("chunk") and exact.has("local"):
		var c: Vector2i = exact["chunk"]
		var l: Vector3 = exact["local"]
		x = float(c.x) * s.CHUNK_SIZE * s.TILE_SIZE + l.x
		z = float(c.y) * s.CHUNK_SIZE * s.TILE_SIZE + l.z
	if normal.y <= 0.5 and action != "dig" and action != "shape":   # a dig's position is the brush centre: no stepping into the face
		var along := -1.0 if action == "mine" else 1.0
		x += along * normal.x * s.TILE_SIZE * 0.5
		z += along * normal.z * s.TILE_SIZE * 0.5
	return { "tile": Vector2i(floori(x / s.TILE_SIZE), floori(z / s.TILE_SIZE)), "xz": Vector2(x, z) }

## The span a mine removes, or {} when it is refused. A top-face hit takes the last
## step of the run whose top is the hit plane (see `runs_topping_at`) and refuses at
## BEDROCK_DEPTH; any other hit takes the STEP_HEIGHT block the ray is INSIDE, and
## falls back to the block below it — a y that lands exactly on a step boundary
## names the cell ABOVE it first, so aiming at the very top edge of a wall (where
## that cell is empty) still mines the wall instead of refusing.
func _mine_span(runs: Array, world_pos: Vector3, normal: Vector3) -> Dictionary:
	if runs.is_empty():
		return {}
	if normal.y > 0.5:
		var top_run: Dictionary = s.VoxelRuns.runs_topping_at(runs, world_pos.y)
		if top_run.is_empty():
			top_run = runs[-1]   # a y on no run boundary: the column's own surface
		var top := float(top_run["top"])
		var bottom = top - s.STEP_HEIGHT
		if bottom < s.BEDROCK_DEPTH:
			return {}   # bedrock: nothing below the floor to yield
		return { "bottom": bottom, "top": top, "material": str(top_run.get("material", "")) }
	var cell: float = floorf(world_pos.y / s.STEP_HEIGHT) * s.STEP_HEIGHT
	for cell_bottom in [cell, cell - s.STEP_HEIGHT]:
		var cb := float(cell_bottom)
		if cb < s.BEDROCK_DEPTH:
			continue
		var cell_top: float = cb + s.STEP_HEIGHT
		for run in runs:
			if float(run["bottom"]) <= cb + 0.000001 and float(run["top"]) >= cell_top - 0.000001:
				return { "bottom": cb, "top": cell_top, "material": str(run.get("material", "")) }
	return {}

## The span a place adds, or {} when it is refused (the cell is already solid, or
## the build cap would be passed). A top-face hit stacks on the run whose top is the
## hit plane (see `runs_topping_at` — a click on a tunnel FLOOR stacks on the floor,
## not on the roof above it); any other hit fills the STEP_HEIGHT cell the ray
## landed on, which is what lets a player lay a ceiling under a tunnel roof.
func _place_span(runs: Array, world_pos: Vector3, normal: Vector3) -> Dictionary:
	var bottom = s.BEDROCK_DEPTH
	if normal.y > 0.5:
		var top_run: Dictionary = s.VoxelRuns.runs_topping_at(runs, world_pos.y)
		if not top_run.is_empty():
			bottom = float(top_run["top"])
		elif not runs.is_empty():
			bottom = float(runs[-1]["top"])   # a y on no run boundary: the column's surface
	else:
		bottom = maxf(floorf(world_pos.y / s.STEP_HEIGHT) * s.STEP_HEIGHT, s.BEDROCK_DEPTH)
	var top = bottom + s.STEP_HEIGHT
	if top > s.build_ceiling():
		return {}
	if s.VoxelRuns.runs_cover_y(runs, bottom + s.STEP_HEIGHT * 0.5):
		return {}   # the cell already holds material
	return { "bottom": bottom, "top": top }

## Append one typed run edit to a tile's op list, and COMPACT the list once it
## outgrows the column it describes.
##
## The list is an append-only log by design — an edit says what the player DID, and
## the column is that log replayed over the natural run — but a log with no bound
## grows forever. Mine and rebuild the same block a few dozen times and every click
## adds a replay step to every column read (meshing, the collision soup, the footing
## sampler, the save manifest) for the rest of the session, in the save file too,
## and the replay is O(ops) per read, so an unbounded log is an unbounded per-frame
## cost on a tile the player is standing next to.
##
## So: keep appending, and past MAX_TILE_OPS rewrite the list as the minimal
## description of what the column IS (`_compact_ops`). The rewrite is exact — both
## shapes resolve to the same runs — and it is bounded by the column's run count
## (a plain column carrying one placed stack is one remove plus two adds), which
## bounds the log until the next compaction. A column that has been mined and put
## back is compacted to NOTHING, because it is its natural self again.
## `compact` false leaves the compaction to the caller (`_compact_if_long`), for a batch adding many ops to one
## column at once.
func _append_edit(tile: Vector2i, op: Dictionary, compact: bool = true) -> void:
	var key = s._tile_key(tile)
	if not s._edits.has(key):
		s._edits[key] = []
		s._index_edit(key)
	var ops: Array = s._edits[key]
	ops.append(op)
	# Phase 194 (#512) — a dig or a place is an edit like any other: the chunk cache signs a build with
	# the revisions of the chunk and its neighbours, so one not bumped here let a cached mesh outlive it.
	s._bump_edit_rev(key)
	if compact:
		_compact_if_long(tile)

## Rewrite `tile`'s log as `_compact_ops` once it is past MAX_TILE_OPS.
func _compact_if_long(tile: Vector2i) -> void:
	var key = s._tile_key(tile)
	if (s._edits.get(key, []) as Array).size() <= s.MAX_TILE_OPS:
		return
	var compacted = s._compact_ops(tile)
	if compacted.is_empty():
		s._set_edit_ops(key, [])   # back to natural: the whole log was cancelled work
	else:
		s._edits[key] = compacted

## The ONE place a tile's op log is written, so the chunk index (`_edits_by_chunk`) cannot
## drift from `_edits` (Phase 42 review pass 10). An EMPTY list drops the tile: it is back to
## its natural self, and both the log entry and its index mark go.
func _set_edit_ops(tile_key: String, ops: Array) -> void:
	if ops.is_empty():
		s._edits.erase(tile_key)
		s._unindex_edit(tile_key)
		s._bump_edit_rev(tile_key)
		return
	s._edits[tile_key] = ops
	s._index_edit(tile_key)
	s._bump_edit_rev(tile_key)

func _bump_edit_rev(tile_key: String) -> void:
	s._bump_chunk_rev(s._chunk_key(s._tile_to_chunk(s._key_to_tile(tile_key))))

func _bump_chunk_rev(ckey: String) -> void:
	s._edit_rev[ckey] = int(s._edit_rev.get(ckey, 0)) + 1

## Record `tile_key` under its chunk in the read-side index (idempotent).
func _index_edit(tile_key: String) -> void:
	var ckey = s._chunk_key(s._tile_to_chunk(s._key_to_tile(tile_key)))
	var bucket: Dictionary = s._edits_by_chunk.get(ckey, {})
	bucket[tile_key] = true
	s._edits_by_chunk[ckey] = bucket

## Drop `tile_key` from the read-side index, and the whole bucket with it when it empties.
func _unindex_edit(tile_key: String) -> void:
	var ckey = s._chunk_key(s._tile_to_chunk(s._key_to_tile(tile_key)))
	var bucket: Dictionary = s._edits_by_chunk.get(ckey, {})
	bucket.erase(tile_key)
	if bucket.is_empty():
		s._edits_by_chunk.erase(ckey)
	else:
		s._edits_by_chunk[ckey] = bucket

## Rebuild the chunk index from the log — the wholesale path (`apply_edits` replaces `_edits`
## in one assignment, so the index is re-derived rather than diffed).
##
## Phase 43 — the vein depletion index (`_vein_taken`) is re-derived in the same pass: it is
## read off the log's deplete ops, never stored beside it.
func _reindex_edits() -> void:
	s._edits_by_chunk = {}
	s._vein_taken = {}
	for key in s._edits:
		s._index_edit(str(key))
		for op in s._edits[key]:
			if op is Dictionary and str(op.get("op", "")) == "deplete":
				s._vein_taken[str(op["vein"])] = int(op["taken"])
	# Phase 61 — veins whose op is not resident keep the count their evicted chunk carried.
	for vid in s._vein_carry.keys():
		if s._vein_taken.has(vid):
			s._vein_carry.erase(vid)
		else:
			s._vein_taken[vid] = int(s._vein_carry[vid])

## The minimal op list resolving a tile's natural runs to the runs it has NOW: the
## natural run(s) removed, then the resolved run(s) re-added. An EMPTY list means
## the column is its natural self again (the mined-then-rebuilt case, where the log
## would otherwise keep both halves of every cancelled pair forever).
##
## Phase 43 — a tile's vein DEPLETION ops are not run edits and are carried over verbatim:
## compaction rewrites what the column IS, and a depletion record is what a vein HAS LOST,
## which no replay of the runs can reconstruct.
func _compact_ops(tile: Vector2i) -> Array:
	var current: Array = s._edits.get(s._tile_key(tile), [])
	var base = s._base_runs_for_tile(tile)
	var runs = s.VoxelRuns.apply_run_ops(base, current)
	var ops: Array = []
	if not s._runs_equal(runs, base):
		for run in base:
			ops.append({ "op": "remove", "bottom": float(run["bottom"]), "top": float(run["top"]) })
		for run in runs:
			ops.append({ "op": "add", "bottom": float(run["bottom"]), "top": float(run["top"]), "material": str(run["material"]) })
	# Phase 301 — what was filled stays filled: each filled span is re-added (over ground already there, so the
	# runs are unchanged) with its `fill` material, after the runs.
	for seg in VoxelRunsRef.fill_spans(current):
		ops.append({ "op": "add", "bottom": float(seg[0]), "top": float(seg[1]), "material": "", "fill": str(seg[2]) })
	for op in current:
		if op is Dictionary and str(op.get("op", "")) == "deplete":
			ops.append(op)
	return ops

## Coerce a loaded edit list into plain { bottom, top, material } / op dicts with
## numeric fields — JSON hands back Variants, and the run algebra compares floats.
##
## An op whose kind is not one of the two known ones is DROPPED, and so is an entry
## that is not a dict at all. Never defaulted: `remove` CARVES and `add` FILLS, so
## defaulting an unrecognized or corrupt op to `remove` turns a damaged save into
## silent terrain damage, while a dropped op is inert — the only safe reading of an
## op this version does not understand.
##
## A height that is not a number (a numeric string counts as one) or is outside the world drops the tile's run edits as a
## whole, its depletions kept: a compacted log is the natural runs removed and the resolved ones added back, so without
## one `add` the rest carves the column to bedrock.
func _normalise_ops(ops: Array, tile_key: String = "") -> Array:
	var out: Array = []
	var bad: Variant = null   # the first run edit whose height cannot be used
	for op in ops:
		if not (op is Dictionary):
			continue
		var o: Dictionary = op
		var kind := str(o.get("op", ""))
		if kind == "deplete":
			# Phase 43 — a vein depletion record (see `_record_depletion`). Kept only when it
			# names a vein and a non-negative count; it never touches the runs.
			var vein_id := str(o.get("vein", ""))
			var taken: int = s.RegionStore.taken_of(o)
			if vein_id != "" and taken >= 0:
				out.append({ "op": "deplete", "vein": vein_id, "taken": taken })
			continue
		if kind != "add" and kind != "remove":
			continue
		var entry := {
			"op":     kind,
			"bottom": s.RegionStore.legacy_height_of(o.get("bottom", 0.0)),
			"top":    s.RegionStore.legacy_height_of(o.get("top", 0.0)),
		}
		if is_nan(entry["bottom"]) or is_nan(entry["top"]):   # Phase 398
			if bad == null:
				bad = o
			continue
		if kind == "add":
			entry["material"] = str(o.get("material", ""))
			# Phase 301 — a fill names the loose natural material it added (`VoxelShape.taggable`: what a fill spends or a
			# smooth moves, never an ore); anything else is dropped, so a tampered file cannot turn ground into ore.
			var fill: Variant = o.get("fill", "")
			if entry["material"] == "" and fill is String and fill != "" and (fill as String).length() <= 40 \
					and VoxelShape.taggable().has(fill):
				entry["fill"] = fill
		out.append(entry)
	if bad != null:
		s.Diag.warn("VoxelSlice: the edits of tile '%s' are dropped: one names a height that is unreadable or outside the world (%s)"
			% [tile_key, str(bad).left(80)])
		out = out.filter(func(op: Dictionary) -> bool: return op["op"] == "deplete")
	return out

## Apply a block edit's terrain mutation (tile resolution + run edit + chunk
## rebuild). Shared by the authoritative mine/place path and the client's
## apply_block_change so host and client derive the identical tile, span, and
## material from the same math. Returns { applied, tile, new_h, pos, material }.
## Dirty-chunk tracking is host-only and done by the callers
## (mine_block/place_block), never here.
func _apply_edit(action: String, position: Vector3, normal: Vector3, material: String, level: int = EditRemesh.NEIGHBOUR) -> Dictionary:
	if action == "settle":
		return s._apply_settle(position, normal, material)
	if action == "dig":
		return _dig.apply_wire(position, normal, material, level)   # Phase 300: the host's brush op
	if action == "shape":
		return _shape.apply_wire(position, normal, material, level)   # Phase 301: fill, flatten or smooth
	if action == RoadRules.OP:
		return _roads.apply_wire(position, normal, material, level)   # Phase 235: one road tile
	var r = s._resolve_edit_tile(action, position, normal)
	var tile: Vector2i = r["tile"]
	var xz: Vector2 = r["xz"]
	if action == "mine":
		var span = s._mine_span(s.get_runs_at_tile(tile), position, normal)
		if span.is_empty():
			return { "applied": false }
		# Phase 43 — the client records the SAME depletion the host did: both evaluate the
		# same field over the same log, so the vein's reserve agrees with nothing extra on
		# the wire (and a re-scope snapshot carries the deplete op if a change was missed).
		# The yield is resolved BEFORE the remove (its depth is the span's), but recorded
		# AFTER it — the host's order in `mine_block` — so an anchor tile's op log is
		# identical on both sides (`_ops_equal` compares positionally) and an exhaustion
		# rebuild never gathers the pre-mine column.
		var yielded: Dictionary = {}
		if str(span["material"]) == "":
			yielded = s.natural_yield(tile, span)
		s._append_edit(tile, { "op": "remove", "bottom": span["bottom"], "top": span["top"] })
		if not yielded.is_empty() and not (yielded["vein"] as Dictionary).is_empty():
			s._record_depletion(yielded["vein"], int(yielded["quantity"]))
		s._rebuild_chunk_at_tile(tile, level)
		return {
			"applied": true, "tile": tile, "new_h": s.column_top_at_tile(tile),
			"pos": Vector3(position.x, float(span["top"]), position.z),
			"material": str(span["material"]),
		}
	if action == "fill":
		# Phase 212 — a settlement structure's column span (`place_structure_blocks`): `position` is the middle of
		# the tile at the span's bottom (as the host's op has it), `normal.y` its height in whole steps, clamped
		# under the build ceiling.
		# Clamping turns NaN into a column from bedrock to the ceiling, so the heights are checked first (Phase 398).
		if not position.is_finite() or not VoxelConsts.edit_height_ok(position.y) or not VoxelConsts.edit_height_ok(position.y + normal.y):
			return { "applied": false }
		var t := Vector2i(floori(position.x / s.TILE_SIZE), floori(position.z / s.TILE_SIZE))
		var bottom := maxf(position.y, s.BEDROCK_DEPTH)
		var top := minf(bottom + maxf(1.0, roundf(normal.y / s.STEP_HEIGHT)) * s.STEP_HEIGHT, s.build_ceiling())
		if top <= bottom or not GameData.MATERIALS.has(material):
			return { "applied": false }
		s._append_edit(t, { "op": "add", "bottom": bottom, "top": top, "material": material })
		s._rebuild_chunk_at_tile(t)
		return { "applied": true, "tile": t, "new_h": top, "pos": Vector3(position.x, top, position.z), "material": material }
	if action == "place":
		var span = s._place_span(s.get_runs_at_tile(tile), position, normal)
		if span.is_empty():
			return { "applied": false }
		s._append_edit(tile, { "op": "add", "bottom": span["bottom"], "top": span["top"], "material": material })
		s._rebuild_chunk_at_tile(tile, level)
		return {
			"applied": true, "tile": tile, "new_h": float(span["top"]),
			"pos": Vector3(xz.x, float(span["top"]), xz.y),
			"material": material,
		}
	return { "applied": false }

## Host only: a mine or place at `tile` may leave loose ground over air in it or a neighbour. A client
## never settles on its own — it applies the host's `settle` changes — so it queues nothing.
func _settle_note(tile: Vector2i) -> void:
	if s.is_authoritative:
		s._settle.push_edit(tile)

## Phase 149 — the settle queue is not stored: every edited column read from disk is queued again, and a
## settled column costs one no-op visit. That covers the columns that were queued or parked when the
## world was saved, so a quit before the sand finished falling leaves nothing floating after the reload.
func _settle_requeue_loaded(tile_keys: Array) -> void:
	if not s.is_authoritative:
		return
	for key in tile_keys:
		s._settle.push(s._key_to_tile(str(key)))

## Columns waiting to settle, parked ones included (a test reads it).
func settle_pending() -> int:
	return s._settle.size() + s._settle.pending_size()

## Settle up to `budget` queued columns; returns how many were processed. A column whose chunk is not
## loaded is parked until it loads (`build_chunk`), not dropped. Host only.
func settle_tick(budget: int = s.SETTLE_BUDGET) -> int:
	if not s.is_authoritative:
		return 0
	var done := 0
	for tile in s._settle.take(budget):
		var ckey = s._chunk_key(s._tile_to_chunk(tile))
		if not s._heightmaps.has(ckey):
			s._settle.defer(ckey, tile)
			continue
		done += 1
		s._settle_tile(tile)
	return done

## Drop the loose runs of one column onto their support through the ordinary edit path. A settle edit
## grants no item and costs no material, and it queues nothing (a vertical fall touches no neighbour).
## Each fall goes to clients as a `settle` change: position = the old span's bottom (tile centre in XZ),
## normal = (old top, new bottom, 0).
func _settle_tile(tile: Vector2i) -> bool:
	var falls = s.Settle.moves(s.get_runs_at_tile(tile), s.is_granular, s.BEDROCK_DEPTH)
	if falls.is_empty():
		return false
	var xz = Vector2((tile.x + 0.5) * s.TILE_SIZE, (tile.y + 0.5) * s.TILE_SIZE)
	for f in falls:
		var from_bottom: float = f["from_bottom"]
		var from_top: float = f["from_top"]
		var to_bottom: float = f["to_bottom"]
		s._append_edit(tile, { "op": "remove", "bottom": from_bottom, "top": from_top })
		s._append_edit(tile, { "op": "add", "bottom": to_bottom, "top": to_bottom + (from_top - from_bottom), "material": f["material"] })
		if s.structures != null:
			s.structures.shift_span(tile, from_bottom, from_top, to_bottom)   # placed blocks keep their owner as they fall
	s.settle_edits += falls.size()
	s._mark_dirty(tile)
	s._rebuild_chunk_at_tile(tile)
	for f in falls:
		var from_bottom: float = f["from_bottom"]
		var from_top: float = f["from_top"]
		# #913 review: every fall, however short, ends the work kept on the span it left and the span it landed on.
		GameBus.block_span_edited.emit(tile, from_bottom, from_top)
		GameBus.block_span_edited.emit(tile, float(f["to_bottom"]), float(f["to_bottom"]) + (from_top - from_bottom))
		if from_bottom - float(f["to_bottom"]) > s.Settle.TREE_CLEAR_DROP_M:
			GameBus.block_edit_resolved.emit(tile, from_top)   # a tree on the fallen ground goes (Phase 116 path)
		GameBus.block_changed.emit("settle", Vector3(xz.x, from_bottom, xz.y), Vector3(from_top, float(f["to_bottom"]), 0.0), str(f["material"]))
	return true

## Client side of a host `settle` change (see `_settle_tile`). The span must be well formed and inside
## the world; anything else is ignored.
func _apply_settle(position: Vector3, normal: Vector3, material: String) -> Dictionary:
	var from_bottom := position.y
	var from_top := normal.x
	var to_bottom := normal.y
	var height := from_top - from_bottom
	# Phase 398: the host names all three heights; NaN passes every comparison below, so check them first.
	if not VoxelConsts.edit_height_ok(from_bottom) or not VoxelConsts.edit_height_ok(from_top) or not VoxelConsts.edit_height_ok(to_bottom):
		return { "applied": false }
	if height <= 0.0 or to_bottom >= from_bottom or to_bottom < s.BEDROCK_DEPTH or from_top > s.build_ceiling() or material == "":
		return { "applied": false }
	if not s.is_granular(material):
		return { "applied": false }   # only loose ground falls: a rock run never moves
	var tile = s._world_to_tile(Vector2(position.x, position.z))
	s._append_edit(tile, { "op": "remove", "bottom": from_bottom, "top": from_top })
	s._append_edit(tile, { "op": "add", "bottom": to_bottom, "top": to_bottom + height, "material": material })
	s._rebuild_chunk_at_tile(tile)
	return { "applied": true, "tile": tile, "new_h": s.column_top_at_tile(tile), "pos": position, "material": material }

## PR #648 review — the remesh level of an edit by `player_id`: this machine's own player's may be attached on the
## main thread at once (`PRIMARY`); a remote actor's takes the next worker, so another player's digging never
## stalls the host's frame.
func _edit_level(player_id: String) -> int:
	return EditRemesh.NEIGHBOUR if _is_remote_actor(player_id) else EditRemesh.PRIMARY

## PR #648 review — this machine's player started work on a block (`work_start_requested`, Phase 259): build the
## chunk as the dig will leave it, now, on a worker (`EditPrebuild`), so the completion only attaches it.
func prebuild_on_work(kind: String, _tree_id: String, position: Vector3, normal: Vector3, exact: Dictionary, player_id: String) -> void:
	if kind != "block" or player_id != "" or not is_instance_valid(s):   # a freed slice's connection can outlive it
		return
	var brush: Dictionary = _dig.plan(position, normal, "", exact) if brush_enabled else {}
	if brush.is_empty():
		prebuild_edit("mine", position, normal, "")
	else:
		var c: Array = brush["op"]["centre"]
		prebuild_edit("dig", Vector3(c[0], c[1], c[2]) * 0.001, normal, VoxelDig.encode(brush["op"], str(brush["tool"]), null))

## Apply `action` to the voxel data for a moment (no rebuild is dispatched: `VoxelBuild.sink`), start the edited
## chunk's build from it, and put every touched log, the depletion and the marks back. False when nothing would
## change, the block is a placed one (the host decides a hit on it) or there is no chunk manager.
func prebuild_edit(action: String, position: Vector3, normal: Vector3, material: String) -> bool:
	var cm: Node = s.chunk_manager
	if cm == null or not ("_m1" in cm) or cm._m1 == null:
		return false
	var tile: Vector2i = s._resolve_edit_tile(action, position, normal)["tile"]
	var keys: Array = _dig.wire_keys(material) if action == "dig" \
		else (_shape.wire_keys(material) if action == "shape" else _edit_keys(action, tile, position, normal))
	if keys.is_empty():
		return false
	var snap: Dictionary = {}
	for k in keys:
		snap[k] = (s._edits[k] as Array).duplicate(true) if s._edits.has(k) else []
	var veins: Dictionary = s._vein_taken.duplicate()
	var partial: Dictionary = s._partial_chunks.duplicate()
	var revs: Dictionary = s._edit_rev.duplicate()
	s._build.sink = {}
	var started := false
	if bool(s._apply_edit(action, position, normal, material).get("applied", false)):
		started = cm._m1.remesh.prebuild.start(s._tile_to_chunk(tile), prebuild_edit.bind(action, position, normal, material))
	for k in snap:
		s._set_edit_ops(k, snap[k])
	s._vein_taken = veins
	s._partial_chunks = partial
	s._edit_rev = revs
	s._build.sink = null
	return started

## The tile keys an edit at `tile` writes: the tile's own and, for a natural mine, its vein's anchor (where the
## depletion op rides). Empty when there is nothing to edit, or the span is a placed block.
func _edit_keys(action: String, tile: Vector2i, position: Vector3, normal: Vector3) -> Array:
	var keys: Array = [s._tile_key(tile)]
	if action != "mine":
		return keys
	var span: Dictionary = s._mine_span(s.get_runs_at_tile(tile), position, normal)
	if span.is_empty() or str(span["material"]) != "":
		return []
	var vein: Dictionary = s.natural_yield(tile, span)["vein"]
	if not vein.is_empty() and not keys.has(s._tile_key(vein["anchor"])):
		keys.append(s._tile_key(vein["anchor"]))
	return keys

## Phase 263 — a client predicts its own player's edit (`EditPrediction.predict`: the ground changes now, the pack
## does not) and the intent carries the prediction's number, so the host's answer keeps or rolls it back.
func _on_mine_requested(position: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> void:
	if s.is_authoritative:
		s.mine_block(position, normal, player_id, exact)
	else:
		GameBus.block_edit_intent.emit("mine", position, normal, "", exact, s._predict.predict("mine", position, normal, "", exact))

## Phase 301 — a fill, flatten or smooth hold completed (`GameBus.ground_shape_requested`): the host shapes the
## ground; a client predicts the whole op and sends the intent (action = the op kind) with its number.
func _on_shape_requested(kind: String, position: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> void:
	if kind == RoadRules.OP:   # Phase 235: a road tile; not predicted (the host's `block_changed` is applied as it comes)
		if s.is_authoritative:
			_roads.lay(position, normal, player_id, exact)
		else:
			GameBus.block_edit_intent.emit(kind, position, normal, "", exact, 0)
	elif s.is_authoritative:
		shape_ground(kind, position, normal, player_id, exact)
	else:
		GameBus.block_edit_intent.emit(kind, position, normal, "", exact, s._predict.predict(kind, position, normal, "", exact))

## Host: shape the ground at the aim with op `kind` (fill | flatten | smooth) for `player_id`, from its own tool,
## skill and runs. `{ success, ... }` as `VoxelShape.execute`; refused with the brush off or a tool without the op.
func shape_ground(kind: String, position: Vector3, normal: Vector3, player_id: String = "", exact: Dictionary = {}) -> Dictionary:
	var fail := { "success": false, "kind": kind, "player_id": player_id }
	if not brush_enabled:
		return fail
	var p: Dictionary = _shape.plan(kind, position, normal, player_id, exact)
	if p.is_empty():
		return fail
	return _shape.execute(p, normal, player_id)

## The inventory an edit by `player_id` resolves against: that player's own pack from
## the registry when one is wired, else this slice's (`""` = this machine's own
## player, the Phase 34 `resolve_player` convention). The same resolve shape
## `CraftingSlice.inventory_for` uses, and for the same reason: one process holds one
## inventory per player, so a host resolving an action for a peer must reach THAT
## player's, never its own (see `mine_block`).
func inventory_for(player_id: String) -> Node:
	if player_id != "" and s.player_registry != null and s.player_registry.has_method("get_inventory"):
		var inv: Node = s.player_registry.get_inventory(player_id)
		if inv != null:
			return inv
	return s.inventory_slice

## Is `player_id` a player whose own client mirrors this inventory over the wire? False
## for `""` (this machine's own player) and for the local id, whose pack is live in this
## process and already in sync — the same test `PeerWiring.sync_peer_own_state` makes
## before it sends. A slice with no registry (an isolated rig) answers true for any
## non-empty id: it cannot tell, and the sync signal is addressee-filtered anyway.
func _is_remote_actor(player_id: String) -> bool:
	if player_id == "":
		return false
	if s.player_registry != null and "local_player_id" in s.player_registry:
		return player_id != str(s.player_registry.local_player_id)
	return true

## Phase 42 review — an edit the host resolved for a REMOTE actor changed that player's
## pack, which lives HERE (the registry's copy) but is mirrored by the peer's own
## client. Without this the client keeps rendering its pre-edit inventory until the next
## snapshot — the client's half of the transfer the review found missing. The signal is
## addressed to its owner (Phase 37), so networking delivers it to that peer ALONE; it
## is the same mechanism the net harness's `inventory_owner` step pins.
func _push_inventory(player_id: String) -> void:
	if not s._is_remote_actor(player_id):
		return
	var inv = s.inventory_for(player_id)
	if inv == null or not inv.has_method("get_contents"):
		return
	GameBus.inventory_synced.emit(player_id, inv.get_contents(), inv.get_durability_data())

## The held item that fells fastest (Phase 296: any item that can do `fell`, an axe), or "".
func _held_axe(inventory: Node) -> String:
	if inventory == null or not inventory.has_method("held_for_work"):
		return ""
	return str(inventory.held_for_work("fell"))

## Phase 260/296 — the work a builder must be able to do to place a block (fabric `Structure.buildWork`), "" for none.
static func build_work() -> String:
	var res: Resource = GameData.WORLD_SYSTEMS.get("Structure", null)
	var v: Variant = res.get("buildWork") if res != null else null
	return str(v) if v != null else ""

## Phase 260/296 — the held item that digs fastest (a shovel), or "".
func _held_shovel(inventory: Node) -> String:
	if inventory == null or not inventory.has_method("held_for_work"):
		return ""
	return str(inventory.held_for_work("dig"))

## The held item that mines fastest (Phase 296: any item that can do `mine`, a pick), or "".
func _held_pick(inventory: Node) -> String:
	if inventory == null or not inventory.has_method("held_for_work"):
		return ""
	return str(inventory.held_for_work("mine"))

func _on_place_requested(position: Vector3, normal: Vector3, player_id: String, material: String, exact: Dictionary = {}) -> void:
	if s.is_authoritative:
		# `material` as received: `place_block` decides whether "" may fall back to this
		# machine's own selection (only for the local actor, never for a remote one).
		var placed: bool = s.place_block(position, normal, material, player_id, exact)
		GameBus.block_place_resolved.emit(player_id, placed)   # #714: the builder's work clip plays only on a placement
	else:
		var chosen = material if material != "" else s._place_material
		var seq: int = s._predict.predict("place", position, normal, chosen) if _holds(chosen) else 0
		GameBus.block_edit_intent.emit("place", position, normal, chosen, exact, seq)

## Phase 263 — a client predicts a placement only of a material its own pack shows (the host still decides), less
## the blocks of it already predicted and not yet confirmed (#649: the pack is debited on the host's answer).
func _holds(material: String) -> bool:
	var inv: Node = s.inventory_slice
	return material != "" and inv != null and inv.has_method("get_item_count") \
		and int(inv.get_item_count(material)) * VoxelDig.slabs_per_item(material) + int(_dig.loose_credit().get(material, 0)) > s._predict.pending_places(material)

## Client-side application of a host-authoritative block edit (see block_changed).
## Delegates to the shared _apply_edit helper so host and client derive the same
## tile and span from the same math.
func apply_block_change(action: String, position: Vector3, normal: Vector3, material: String) -> void:
	s._apply_edit(action, position, normal, material)

## Phase 368 — how far above its own column's top an aim must float before it is read as a taller neighbour's.
const BOULDER_AIM_SLACK := 0.02
## Phase 368 — how far inside the boulder's tile a moved aim lands, so the tile it resolves to is never a border.
const BOULDER_AIM_INSET := 0.01

## Phase 368 — the aim, moved onto the boulder whose drawn skirt it hit: `{ position, exact }`. The smooth ground slopes
## between tile centres (`VoxelSmooth`), so the round edge of a laid boulder (a `fill` edit, `lay_boulders`) is drawn
## over the soil tiles round it, and a hit on that edge resolves to the soil column below the aim, whose yield is soil
## (a pick was refused with `needs_shovel`). When the column the aim resolves to (natural ground on top) lies below the
## aim by more than `BOULDER_AIM_SLACK`, holds no fill itself, and a neighbour (of the eight) is taller with rock filled on
## its top (a boulder, or rock a player filled in: the drawn skirt is that rock's either way), the aim moves to the
## nearest point of the nearest such neighbour, lowered to its top: the yield is then that neighbour's fill. An aim
## within its own column (the soil beside a boulder, aimed at its top) is kept. Pure, and a moved aim moves no further,
## so every caller (`work_target`, `dig_refusal`, `mine_block`, `VoxelDig.plan`) agrees whichever moved it first, and
## the host's `block_changed("mine")` carries the moved position, which a client resolves to the same tile.
func boulder_aim(world_pos: Vector3, normal: Vector3, exact: Dictionary = {}) -> Dictionary:
	var out := { "position": world_pos, "exact": exact }
	var probe: Dictionary = s._resolve_edit_tile("mine", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	var runs: Array = s.get_runs_at_tile(tile)
	if runs.is_empty() or str(runs[-1].get("material", "")) != "":
		return out
	var top := float(runs[-1]["top"])
	if world_pos.y <= top + BOULDER_AIM_SLACK or not fill_spans_of(tile).is_empty():
		return out   # within its own column, or a filled column (a boulder's flank, shaped ground): its own spans decide
	var xz: Vector2 = probe["xz"]
	var best_d := INF
	var best_p := Vector2.ZERO
	var best_top := 0.0
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if dx == 0 and dz == 0:
				continue
			var n: Vector2i = tile + Vector2i(dx, dz)
			var nr: Array = s.get_runs_at_tile(n)
			if nr.is_empty() or str(nr[-1].get("material", "")) != "":
				continue
			var nt := float(nr[-1]["top"])
			if nt <= top + BOULDER_AIM_SLACK or not TutorialMarker.is_rock(VoxelRunsRef.fill_in(fill_spans_of(n), nt - s.STEP_HEIGHT * 0.5)):
				continue   # not taller, or no rock filled on top (a natural slope, soil a player shaped): the aim's own column decides
			var lo := Vector2(float(n.x) * s.TILE_SIZE, float(n.y) * s.TILE_SIZE) + Vector2.ONE * BOULDER_AIM_INSET
			var p := xz.clamp(lo, lo + Vector2.ONE * (s.TILE_SIZE - 2.0 * BOULDER_AIM_INSET))
			var d := p.distance_to(xz)
			if d < best_d:
				best_d = d
				best_p = p
				best_top = nt
	if best_d == INF:
		return out
	var delta := Vector3(best_p.x - xz.x, minf(world_pos.y, best_top) - world_pos.y, best_p.y - xz.y)
	out["position"] = world_pos + delta
	if exact.has("chunk") and exact.has("local"):
		var moved := exact.duplicate()
		moved["local"] = (exact["local"] as Vector3) + delta
		out["exact"] = moved
	return out

## Phase 259 — what mining here would take, without touching anything: `{ material, key }` for the span `mine_block`
## would remove (a placed block's own material, else the natural yield), or `{}` when there is nothing to mine.
## `key` names the span (tile and bottom), so work on one block is never completed on another.
func work_target(world_pos: Vector3, normal: Vector3, exact: Dictionary = {}) -> Dictionary:
	var aim := boulder_aim(world_pos, normal, exact)   # Phase 368: a hit on a boulder's drawn edge is the boulder
	world_pos = aim["position"]
	exact = aim["exact"]
	var probe = s._resolve_edit_tile("mine", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	if TerrainSlice.in_closed_site(probe["xz"]):
		return {}
	var span = s._mine_span(s.get_runs_at_tile(tile), world_pos, normal)
	if span.is_empty():
		return {}
	var material := str(span["material"])
	var natural := material == ""
	if natural:
		material = str(_natural_yield(tile, span)["material"])
	return { "material": material, "natural": natural, "key": "block:%d,%d,%.2f" % [tile.x, tile.y, float(span["bottom"])],
		"top": float(span["top"]) }   # #913: the span top binds kept work to this block (`WorkHost.block_stamp`)

## Phase 325 — why `player_id` may not dig at the aim, decided before the hold is timed and again at its completion,
## or "" when the dig is allowed. Every reason is one the player can be told up front:
##   nothing          no span to dig there (air, bedrock, a closed site)
##   newcomer_ground  natural ground on a newcomer ground's protected centre (`NewcomerGrounds.in_claim_zone`, the
##                    zone block placement and ground shaping already keep): a spawn is never dug out either
##   foreign_circle   natural ground inside another clan's circle (`foreign_circle_at`, as for building): the land
##                    is that clan's
##   no_permission    a placed block whose structure lets the actor edit but not take apart (`plan_mine`)
##   needs_pick       natural rock or ore with no working pick in hand (Phase 303)
##   needs_shovel     natural soil with no working shovel in hand (Phase 363: no bare-hands digging, nor with a pick)
## A placed block of someone else's is not refused here: a hit on it damages it (Phase 205), however long it takes.
## A brush checks every tile it would cut, so a dig beside a circle never reaches into it. A dig never claims land.
func dig_refusal(player_id: String, world_pos: Vector3, normal: Vector3, exact: Dictionary = {}) -> String:
	var aim := boulder_aim(world_pos, normal, exact)   # Phase 368: a hit on a boulder's drawn edge is the boulder
	world_pos = aim["position"]
	exact = aim["exact"]
	var tgt := work_target(world_pos, normal, exact)
	if tgt.is_empty():
		return "nothing"
	var probe: Dictionary = s._resolve_edit_tile("mine", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	var inventory: Node = s.inventory_for(player_id)
	if not bool(tgt["natural"]):
		if s.structures != null and s.structures.has_method("plan_mine"):
			var span: Dictionary = s._mine_span(s.get_runs_at_tile(tile), world_pos, normal)
			var plan: Dictionary = s.structures.plan_mine(player_id, tile, float(span["bottom"]), float(span["top"]),
				_method_of(s._held_pick(inventory), _held_axe(inventory)))
			if str(plan["verdict"]) == "refused" and str(plan.get("reason", "")) == "no_permission":
				return "no_permission"
		return "pack_full" if no_room(inventory, str(tgt["material"])) else ""
	var tiles: Array = [tile]
	if brush_enabled:
		var brush: Dictionary = _dig.plan(world_pos, normal, player_id, exact)
		if not brush.is_empty():
			for t in _dig.preview(brush["op"], str(brush["tool"]))["tiles"]:
				var bt := Vector2i(int(t[0]), int(t[1]))
				if not tiles.has(bt):
					tiles.append(bt)
	var where := land_refusal(player_id, tiles)
	if where != "":
		return where
	var missing_tool := tool_refusal(true, str(tgt["material"]), inventory)
	if missing_tool != "":
		return missing_tool
	return "pack_full" if no_room(inventory, str(tgt["material"])) else ""

## A pack with no room for even one unit of `material`: a dig or mine is refused at its start, before any time is
## spent. Only the start asks: a pack that fills during the hold still digs, keeping what fits (`VoxelDig._bank`).
static func no_room(inventory: Node, material: String) -> bool:
	return inventory != null and material != "" and inventory.has_method("can_add_items") \
		and not inventory.can_add_items({ material: 1 })

## Phase 325 — "newcomer_ground" or "foreign_circle" when any of `tiles` lies on land `player_id` may not dig, else "".
func land_refusal(player_id: String, tiles: Array) -> String:
	var seed_v: int = s._world_seed()
	var st: Node = s.structures
	for t: Vector2i in tiles:
		var xz := Vector2((float(t.x) + 0.5) * s.TILE_SIZE, (float(t.y) + 0.5) * s.TILE_SIZE)
		if NewcomerGrounds.in_claim_zone(seed_v, xz.x, xz.y):
			return "newcomer_ground"
		if st != null and st.has_method("foreign_circle_at") and int(st.foreign_circle_at(player_id, xz)) != 0:
			return "foreign_circle"
	return ""

## Phase 325 — what the host logs about a dig it refused: the tile, whether it lies in a newcomer ground's claim zone,
## the clan circle (sid, 0 for none) of a clan the actor is not in, and what is there (natural or placed, the yield).
func dig_context(player_id: String, world_pos: Vector3, normal: Vector3, exact: Dictionary = {}) -> String:
	var aim := boulder_aim(world_pos, normal, exact)   # Phase 368: a hit on a boulder's drawn edge is the boulder
	world_pos = aim["position"]
	exact = aim["exact"]
	var probe: Dictionary = s._resolve_edit_tile("mine", world_pos, normal, exact)
	var tile: Vector2i = probe["tile"]
	var xz := Vector2((float(tile.x) + 0.5) * s.TILE_SIZE, (float(tile.y) + 0.5) * s.TILE_SIZE)
	var st: Node = s.structures
	var circle: int = int(st.foreign_circle_at(player_id, xz)) if st != null and st.has_method("foreign_circle_at") else 0
	var tgt := work_target(world_pos, normal, exact)
	return "tile=%d,%d aim_y=%.2f top=%.2f newcomer_zone=%s foreign_circle=%d target=%s" % [tile.x, tile.y, world_pos.y,
		s.column_top_at_tile(tile), str(NewcomerGrounds.in_claim_zone(s._world_seed(), xz.x, xz.y)), circle,
		"none" if tgt.is_empty() else "%s:%s" % ["natural" if bool(tgt["natural"]) else "placed", str(tgt["material"])]]

## Phase 363 — the tool a natural `material` wants and `inventory` does not hold: "needs_pick" (rock or ore, Phase 303),
## "needs_shovel" (soil: only a shovel digs it, never bare hands or a pick), else "". Placed blocks keep their own rules.
func tool_refusal(natural: bool, material: String, inventory: Node) -> String:
	if needs_pick(natural, material, inventory):
		return "needs_pick"
	if needs_shovel(natural, material, inventory):
		return "needs_shovel"
	return ""

## Phase 363 — true when a natural `material` is soil (the table's `dig` action) and `inventory` holds no shovel.
func needs_shovel(natural: bool, material: String, inventory: Node) -> bool:
	return shovel_only and natural and WorkTime.action_for_material(material) == "dig" and _held_shovel(inventory) == ""

## Phase 303 — only a pick takes natural rock or ore: true when the yield of a natural `material` is rock or ore
## and `inventory` holds no working pick. Placed blocks keep their own rules (`StructureSlice.plan_mine`).
func needs_pick(natural: bool, material: String, inventory: Node) -> bool:
	return pick_only and natural and TutorialMarker.is_rock(material) and _held_pick(inventory) == ""
