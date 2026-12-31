extends "res://src/core/wiring.gd"
## Tutorial wiring (Phase 186) — client-side only. It feeds `TutorialSlice` from the events this machine already
## sees (jumps, crafting, stations, research, kills, carcasses, the bed, respawns, chat, worn gear, windows, movement)
## and shows the card. It sends nothing to the host and changes no game state.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const Rules := preload("res://src/tutorial/tutorial_rules.gd")
const TutorialSlice := preload("res://src/tutorial/tutorial_slice.gd")
const TutorialCard := preload("res://src/tutorial/tutorial_card.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
const BedStore := preload("res://src/world/bed_store.gd")
const ShelterRule := preload("res://src/world/shelter_rule.gd")
const StationSlice := preload("res://src/world/station_slice.gd")
const SkillTiers := preload("res://src/core/skill_tiers.gd")
const I18n := preload("res://src/core/i18n.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const BuildPlacer := preload("res://src/player/build_placer.gd")
const ShelterGuide := preload("res://src/tutorial/shelter_guide.gd")

## A jump of the body bigger than this in one frame is a teleport, not walking (m).
const TELEPORT_M := 20.0
## Degrees the look must turn the camera to count as looking around.
const LOOK_DEGREES := 30.0
## Seconds between shelter checks while `build_shelter` is open.
const SHELTER_CHECK_S := 1.0
## The steps the bed's marker and its open sides are shown for (Phase 402).
const SHELTER_STEPS := ["place_wall", "build_shelter"]
## Stations farther than this (m) from the player are not counted as the player's when seeding a veteran.
const SEED_STATION_M := 150.0
## Phase 290 — while no spot was found for a step's marker, search again only every MARKER_RETRY_S and once the
## player has moved MARKER_RETRY_M from the last search (the search reads every column in its radius).
const MARKER_RETRY_S := 5.0
const MARKER_RETRY_M := 15.0
## Microseconds of column reads a frame gives a running marker search.
const MARKER_BUDGET_USEC := 2000

var slice: TutorialSlice = null
var card: TutorialCard = null
var _layer: CanvasLayer = null
var _last_pos: Vector3 = Vector3.ZERO
var _have_pos: bool = false
var _pack: Dictionary = {}
var _skills: Dictionary = {}
var _skills_known: bool = false
var _pack_known: bool = false
var _pack_dirty: bool = false
## Items crafted since the last frame, so the pack growing by them is not counted as gathered.
var _crafted: Dictionary = {}
var _bed: Dictionary = {}
var _shelter_clock: float = 0.0
## Phase 402 — what the hand has shown this session (`_note_new`).
var _hand_noted: Dictionary = {}
var _seeded: bool = false
## Phase 369 — the tutorial or the player's state may have changed since the steps the player already meets were last
## passed: set by `tutorial_changed`, a pack change and every SHELTER_CHECK_S (a pack, a station or a bed that arrives
## after the record, or a shelter finished, is read again).
var _facts_dirty: bool = true
var _look_from: float = 0.0
## Phase 290 — the beacon of the step marker on show (null when none), and when the last failed search ran.
var marker: TutorialMarker = null
var _marker_step := ""
var _marker_clock: float = 0.0
var _marker_from := Vector2i(1 << 30, 0)   ## the tile the last failed search ran from
var _search: TutorialMarker.Search = null   ## the search running for the step, a slice a frame
## The step whose marker is shown, recomputed only when the tutorial state changes (`tutorial_changed`).
var _marker_target: Dictionary = {}
var _marker_dirty := true
## Phase 402 — the bed's marker and the open sides round it (null when the shelter is not being built).
var guide: ShelterGuide = null

func _connect_all() -> void:
	connect_bus(GameBus.tutorial_event, _on_event)
	connect_bus(GameBus.craft_resolved, _on_craft_resolved)
	connect_bus(GameBus.station_placed_by_me, _on_station_placed)   # Phase 268 — this player's own stations
	connect_bus(GameBus.settlement_resolved, _on_settlement_resolved)
	connect_bus(GameBus.technology_unlocked, _on_tech_unlocked)
	connect_bus(GameBus.creature_died, _on_creature_died)
	connect_bus(GameBus.harvest_resolved, _on_harvest_resolved)
	connect_bus(GameBus.bed_synced, _on_bed_synced)
	connect_bus(GameBus.player_respawned, _on_respawned)
	connect_bus(GameBus.chat_intent, _on_chat)
	connect_bus(GameBus.equipment_changed, _on_equipment_changed)
	connect_bus(GameBus.inventory_changed, _on_inventory_changed)
	connect_bus(GameBus.waystones_synced, _on_waystones_synced)
	connect_bus(GameBus.tutorial_changed, _on_changed)
	connect_bus(GameBus.player_teleport, _on_teleport)
	connect_bus(GameBus.waystone_travel_resolved, _on_waystone_travel)
	connect_bus(GameBus.piece_placed, _on_piece_placed)
	connect_bus(GameBus.block_place_material_changed, func(_m: String) -> void: _note_hand())
	connect_bus(GameBus.held_item_synced, func(_pid: String, _item: String) -> void: _note_hand())
	connect_bus(GameBus.own_held_item_synced, func(_item: String) -> void: _note_hand())

## Build the slice and the card once the UI exists (not on a dedicated server).
func attach() -> void:
	if root._is_server:
		return
	slice = TutorialSlice.new()
	root.add_child(slice)
	slice.load_saved()
	_layer = CanvasLayer.new()
	_layer.layer = TutorialCard.LAYER
	root.add_child(_layer)
	card = TutorialCard.new()
	card.anchor_left = 1.0
	card.anchor_right = 1.0
	card.anchor_top = 0.0
	card.anchor_bottom = 0.0
	card.fit_to(root.get_viewport().get_visible_rect().size)
	root.get_viewport().size_changed.connect(func() -> void: card.fit_to(root.get_viewport().get_visible_rect().size))
	_layer.add_child(card)
	card.checklist = checklist_text
	card.bind(slice)

func _local() -> String:
	return root._registry.local_player_id

## Mark steps done that the save already satisfies, so a veteran is not taught to walk. Once, after the pack
## and the record are known.
func seed_from_player() -> void:
	if _seeded or slice == null or not slice.is_fresh():
		return
	var rec: Dictionary = root._registry.get_record(_local())
	if rec.is_empty():
		return   # the record has not arrived yet; try again next tick
	_seeded = true
	slice.mark_done_silently(Rules.ids_satisfied(_player_facts(rec), slice.steps()))

## Phase 369 — whenever the tutorial changed (a step done, the save loaded, a restart), pass the steps now eligible
## whose goal the player already meets, so a technology researched or an item made before its step came up does not
## leave the step stuck. Waits for the record, like the seeding.
func pass_met_steps() -> void:
	if not _facts_dirty or slice == null:
		return
	var rec: Dictionary = root._registry.get_record(_local())
	if rec.is_empty():
		return
	_facts_dirty = false
	var any_fact := false
	for s in Rules.eligible(slice.state, slice.steps()):
		if Rules.FACT_KINDS.has(str(s["trigger"]["kind"])):
			any_fact = true
			break
	if not any_fact:
		return   # nothing open a fact could pass: skip reading the pack, the stations and the bed
	_check_shelter()   # Phase 402: a shelter closed this moment is an event, like the pieces that closed it
	if not slice.complete_met(_player_facts(rec)).is_empty() and card != null:
		card.show_check()

## The player's facts for `TutorialRules.facts_complete`, from the record, the pack, the stations near the player
## and the bed.
func _player_facts(rec: Dictionary) -> Dictionary:
	var here: Vector3 = root._player.get_position() if root._player != null else Vector3.ZERO
	var sheltered := not _bed.is_empty() and root._voxel != null and _bed_sheltered(_bed)
	var facts := facts_of(rec, root._inventory.get_contents(), root._station.get_all_stations(), here, sheltered)
	facts["works"] = _works_in_hand()
	facts["block"] = BuildPlacer.material_of(root._voxel) != ""
	facts["pieces"] = ["wall"] if _bed_has_wall() else []
	return facts

## The facts a record, a pack's `contents`, the placed `stations` (those within SEED_STATION_M of `here` count as the
## player's) and the bed's shelter show. Pure, so the suite builds a player's facts without a world.
static func facts_of(rec: Dictionary, contents: Dictionary, stations: Array, here: Vector3, sheltered: bool) -> Dictionary:
	var facts := { "items": contents.duplicate(), "tags": {}, "stations": [], "placed": [], "bed": false, "shelter": sheltered,
		"slots": [], "technologies": [], "waystones": false, "tier_up": false }
	for key in contents:
		facts["tags"][key] = _tags_of(str(key))
	for st in stations:
		var sp: Variant = st.get("position", null)
		if sp is Vector3 and Vector2((sp as Vector3).x - here.x, (sp as Vector3).z - here.z).length() > SEED_STATION_M:
			continue
		facts["stations"].append(str(st.get("type", "")))
		var made: String = StationSlice.placement_item(str(st.get("type", "")))   # Phase 404 — a placed station was crafted
		if made != "" and not facts["placed"].has(made):
			facts["placed"].append(made)
			facts["tags"][made] = _tags_of(made)
	facts["bed"] = BedStore.from_record(rec) != null
	var worn: Variant = rec.get("equipment", {})
	if worn is Dictionary:
		for slot in worn:
			if str(worn[slot]) != "":
				facts["slots"].append(str(slot))
	var tech: Variant = rec.get("technology", {})
	if tech is Dictionary:
		for k in tech:
			var v: Variant = tech[k]
			if str((v as Dictionary).get("status", "") if v is Dictionary else v) in ["researched", "unlocked", "done"]:
				facts["technologies"].append(str(k))
	var ways: Variant = rec.get("waystones", [])
	facts["waystones"] = ways is Array and not (ways as Array).is_empty()
	var tiers: Variant = rec.get("skills", {})
	if tiers is Dictionary:
		for skill in tiers:
			var tier := str(tiers[skill])
			if SkillTiers.is_valid_tier(tier) and SkillTiers.rank(tier) > 0:
				facts["tier_up"] = true
				break
	return facts

## The tags an item or material carries for the trigger tables: `material`, its equipment category (Phase 296: axe,
## pick, knife…, `EquipmentRules.category_of`); `creature` is not one.
static func _tags_of(key: String) -> Array:
	var tags: Array = []
	if GameData.MATERIALS.has(key):
		tags.append("material")
		if TutorialMarker.is_rock(key):
			tags.append("rock")
	var cat := EquipmentRules.category_of(key)
	if cat != "":
		tags.append(cat)
	return tags

func _note(kind: String, params: Dictionary = {}) -> void:
	if slice == null:
		return
	if slice.note_event(kind, params) != "" and card != null:
		card.show_check()

func _on_event(kind: String, params: Dictionary) -> void:
	_note(kind, params)

func _on_changed() -> void:
	_marker_dirty = true
	_facts_dirty = true

## The player was moved (admin teleport, waystone travel, respawn): a marker found round the old spot may now be
## far away, so search again round the new one.
func _on_teleport(_pos: Dictionary) -> void:
	relocate_marker()

func _on_waystone_travel(player_id: String, ok: bool, _reason: String) -> void:
	if ok and (player_id == "" or player_id == _local()):
		relocate_marker()

## Drop the shown marker and any running search, and search again for the same step on the next tick.
func relocate_marker() -> void:
	_search = null
	_drop_marker()
	_marker_clock = MARKER_RETRY_S
	_marker_from = Vector2i(1 << 30, 0)

func _on_craft_resolved(result: Dictionary) -> void:
	if not bool(result.get("success", false)):
		return
	var crafter := str(result.get("player_id", ""))
	if crafter != "" and crafter != _local() and crafter != "player":
		return
	for out in result.get("outputs", []):
		var key := str(out.get("item", ""))
		_crafted[key] = int(_crafted.get(key, 0)) + int(out.get("quantity", 1))
		_note("item_crafted", { "item": key, "tags": _tags_of(key) })

func _on_station_placed(_id: String, type: String) -> void:
	_note("station_placed", { "type": type })

## Phase 198 — the local player's project intents, once the host accepted them (a client gets the result
## re-emitted on its own bus).
func _on_settlement_resolved(player_id: String, action: String, ok: bool, _reason: String) -> void:
	if not ok or (player_id != _local() and player_id != ""):
		return
	match action:
		"project_start":
			_note("project_started")
		"project_give":
			_note("project_contributed")

func _on_tech_unlocked(tech_id: String, player_id: String) -> void:
	if player_id == _local() or player_id == "" or player_id == "player":
		_note("technology_researched", { "technology": tech_id })

func _on_creature_died(entity_id: String, _pos: Vector3, killer_id: String, _landing: Vector3) -> void:
	if killer_id == _local() or killer_id == "player":
		_note("creature_killed", { "creature": entity_id, "tags": ["creature"] })

func _on_harvest_resolved(player_id: String, _carcass: String, reason: String, _items: Array) -> void:
	if reason == "" and (player_id == _local() or player_id == "player" or player_id == ""):
		_note("carcass_harvested")

func _on_bed_synced(player_id: String, bed: Dictionary) -> void:
	if player_id != _local():
		return
	_bed = bed
	if bed.is_empty():
		return
	_note("bed_placed")
	_check_shelter()

## The bed may be walled and roofed long after it is placed, so this runs on a timer while the step is open.
func _check_shelter() -> void:
	if _bed.is_empty() or slice == null or slice.is_done("build_shelter"):
		return
	if _bed_sheltered(_bed):
		_note("shelter_complete")

func _bed_sheltered(bed: Dictionary) -> bool:
	return ShelterRule.is_sheltered(TutorialMarker.to_vector(bed), root._voxel.get_runs_at_tile)

## Phase 402 — whether the player walled a side of the bed, block by block or with a piece.
func _bed_has_wall() -> bool:
	if _bed.is_empty() or root._voxel == null:
		return false
	return ShelterRule.SIDES.any(func(dir: Vector2i) -> bool:
		return ShelterRule.is_side_closed(TutorialMarker.to_vector(_bed), root._voxel.get_runs_at_tile, ShelterRule.rules(), dir, true))

## The works the shelter steps wait for that the item in the player's hand can do.
func _works_in_hand() -> Array:
	var inv: Node = root._inventory
	if inv == null or not inv.has_method("held_for_work"):
		return []
	return ["build"].filter(func(w: String) -> bool: return str(inv.held_for_work(w)) != "")

## The hand or the selected box changed: what they show is an event too, so the step passes at once.
func _note_hand() -> void:
	if slice == null:
		return
	for w: String in _works_in_hand():
		_note_new("tool_held", { "work": w })
	if BuildPlacer.material_of(root._voxel) != "":
		_note_new("block_selected", {})

## Note what the hand shows once a session, and again while its step is open (it changes all session long, and the
## history is capped).
func _note_new(kind: String, params: Dictionary) -> void:
	var key := "%s %s" % [kind, str(params)]
	if not _hand_noted.has(key) or Rules.eligible(slice.state, slice.steps()).any(func(s: Dictionary) -> bool: return Rules.event_completes(s, kind, params)):
		_hand_noted[key] = true
		_note(kind, params)

func _on_piece_placed(piece: String, player_id: String) -> void:
	if player_id == "" or player_id == "player" or player_id == _local():
		_note("piece_placed", { "pieceKind": BuildPieces.kind_of(piece) })

## Phase 402 — what the shelter still needs, on the card of the step that builds it, as `ShelterRule` reads it.
func checklist_text(step_id: String) -> String:
	if step_id != "build_shelter" or root._voxel == null:
		return ""
	if _bed.is_empty():
		return I18n.t("tutorial.shelter.no_bed")
	return checklist_lines(ShelterRule.checklist(TutorialMarker.to_vector(_bed), root._voxel.get_runs_at_tile))

static func checklist_lines(c: Dictionary) -> String:
	return "%s\n%s" % [I18n.t("tutorial.shelter.walls", [I18n.number(c["walls"]), I18n.number(c["need"])]),
		I18n.t("tutorial.shelter.roof_done" if c["roof"] else "tutorial.shelter.roof_missing")]

## The bed's marker and its open sides while the shelter is the next thing to build; the card's list is read again.
func _update_guide() -> void:
	var step := str(slice.current_step().get("id", ""))
	if not SHELTER_STEPS.has(step) or _bed.is_empty() or root._voxel == null:
		_drop_guide()
		return
	if guide == null:
		guide = ShelterGuide.new()
		root.add_child(guide)
	guide.show_for(_bed, ShelterRule.checklist(TutorialMarker.to_vector(_bed), root._voxel.get_runs_at_tile))
	if card != null and step == "build_shelter":
		card.refresh()

func _drop_guide() -> void:
	if guide != null and is_instance_valid(guide):
		guide.queue_free()
	guide = null

func _on_respawned(_pos: Vector3) -> void:
	_note("respawned")
	relocate_marker()

func _on_chat(text: String, pid: String) -> void:
	if pid == "" or pid == _local():
		if not text.begins_with("/"):
			_note("chat_sent")

func _on_equipment_changed(player_id: String, worn: Dictionary) -> void:
	if player_id == _local() or player_id == "":
		for slot in worn:
			if str(worn[slot]) != "":
				_note("item_equipped", { "slot": str(slot) })

## The local pack changed: what it gained is what was gathered (picked up, mined, felled or crafted).
func _on_inventory_changed() -> void:
	_facts_dirty = true
	_pack_dirty = true   # read in `tick`, after this frame's craft results have been seen

func _scan_pack() -> void:
	_pack_dirty = false
	var contents: Dictionary = root._inventory.get_contents()
	if _pack_known:
		for key in contents:
			var gained := int(contents[key]) - int(_pack.get(key, 0))
			var made := mini(gained, int(_crafted.get(key, 0)))
			if made > 0:
				gained -= made
				_crafted[key] = int(_crafted[key]) - made
			if gained > 0:
				_note("item_gathered", { "item": str(key), "tags": _tags_of(str(key)), "count": gained })
	_pack = contents.duplicate()
	_pack_known = true

func _on_waystones_synced(player_id: String, station_ids: Array) -> void:
	if player_id == _local() and not station_ids.is_empty():
		_note("waystone_discovered")

func tick(delta: float) -> void:
	if slice == null or root._player == null:
		return
	seed_from_player()
	if _pack_dirty or not _pack_known:
		_scan_pack()
	pass_met_steps()
	_crafted.clear()
	_shelter_clock += delta
	if _shelter_clock >= SHELTER_CHECK_S:
		_shelter_clock = 0.0
		_check_shelter()
		_update_guide()
		_facts_dirty = true
	var pos: Vector3 = root._player.get_position()
	if _have_pos:
		var d := Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z).length()
		if d > 0.0 and d < TELEPORT_M:
			_note("moved_metres", { "metres": d })
	_last_pos = pos
	_have_pos = true
	if root._player.look_degrees - _look_from >= LOOK_DEGREES:
		_note("camera_turned")
		_look_from = root._player.look_degrees
	var tiers: Variant = root._registry.get_record(_local()).get("skills", {})
	if tiers is Dictionary:
		if tiers != _skills:
			if _skills_known:
				_note("skill_tier_up")
			_skills = (tiers as Dictionary).duplicate()
		_skills_known = true
	_update_marker(delta)
	if guide != null:
		guide.follow(root._player.get_world_pos(), root._player.get_scene_position())

## Phase 290 — show the marker of the first eligible step that has one: searched round the player when the step comes
## up, MARKER_BUDGET_USEC a frame (again, while nothing was found, every MARKER_RETRY_S once the player has moved
## MARKER_RETRY_M), then kept where it is until the step is done.
func _update_marker(delta: float) -> void:
	if _marker_dirty:
		_marker_dirty = false
		_marker_target = TutorialMarker.marker_step(Rules.eligible(slice.state, slice.steps()))
	var step := _marker_target
	var id := str(step.get("id", ""))
	if id != _marker_step:
		_marker_step = id
		_marker_clock = MARKER_RETRY_S
		_marker_from = Vector2i(1 << 30, 0)
		_search = null
		_drop_marker()
	if id == "":
		return
	if marker == null:
		if _search == null:
			_marker_clock += delta
			if _marker_clock < MARKER_RETRY_S or root._voxel == null:
				return
			var from := TutorialMarker.tile_of(root._player.get_world_pos())
			if Vector2(from - _marker_from).length() * TutorialMarker.TILE < MARKER_RETRY_M:
				return
			_marker_clock = 0.0
			_search = TutorialMarker.search(step["marker"], from, root._voxel)
			if _search == null:
				_marker_from = from
				return
		if not _search.step(MARKER_BUDGET_USEC):
			return
		var srch := _search
		_search = null
		if srch.hit.is_empty():
			_marker_from = srch.origin
			return
		marker = TutorialMarker.new()
		marker.set_target(step, srch.hit)
		root.add_child(marker)
	marker.follow(root._player.get_world_pos(), root._player.get_scene_position())

## Phase 290 — the beacon goes with the wiring.
func unwire() -> void:
	_search = null
	_drop_marker()
	_drop_guide()
	super.unwire()

func _drop_marker() -> void:
	if marker != null and is_instance_valid(marker):
		marker.queue_free()
	marker = null
