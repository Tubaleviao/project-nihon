extends "res://src/core/wiring.gd"
## Phase 352 — keeping animals. The host records every tame animal (up to the fabric's caps), tells it to stay or
## follow, feeds it, breeds it and takes its produce; every time is a world-clock reading, so nothing runs per frame.
## A record outlives the chunk its animal was born in: once a second a record without a live instance gets one again.
## Each player's machine is told what it may see (no player ids): who is young, and which animals are its own.
##
##   IN  : husbandry_intent(action, args, player_id)   "stay", "follow", "feed", "collect" with {id}
##   OUT : system_message("husbandry.ok.<action>" | "husbandry.refused.<reason>")

const Rules := preload("res://src/creature/husbandry_rules.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const Gathered := preload("res://src/chat/gathered.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

const SYNC_SECONDS := 1.0
const ACTIONS := ["stay", "follow", "feed", "collect"]
const MAX_ID := 96

## Host: instance id -> { species, owner, stay, pos, fed, primed, born, produced, bred }.
var records: Dictionary = {}
## This machine's view: instance id -> { species, young, mine, clan, stay, ready, wants }.
var view: Dictionary = {}
var _next: int = 0
var _last: Dictionary = {}
var _told: Dictionary = {}   # player id -> the hash of what it was last told
var _players: Dictionary = {}
var _applied: Dictionary = {}   # instance ids this machine has bound at least once
var _accum := 0.0
## Test seams: `() -> float` world days, `(pid) -> Vector3 or null`, `() -> float` monotonic seconds.
var days: Callable = Callable()
var position_of: Callable = Callable()
var mono_sec: Callable = Callable()

func _connect_all() -> void:
	Rules.ready = []
	connect_bus(GameBus.husbandry_intent, _on_intent)
	connect_bus(GameBus.creature_tamed, _on_tamed)
	connect_bus(GameBus.player_joined, _on_player_joined)
	connect_bus(GameBus.own_state_synced, _on_own_state)

func _now() -> float:
	return float(days.call()) if days.is_valid() else root._clock.time_days

func _pos(pid: String) -> Variant:
	return position_of.call(pid) if position_of.is_valid() else root._chest_wiring.player_pos(pid)

func _same_clan(a: String, b: String) -> bool:
	return root._clans != null and root._clans.same_clan(a, b)

# --- intents ---------------------------------------------------------------------------------------------

func _on_intent(action: String, args: Dictionary, player_id: String) -> void:
	if root._is_client:
		if player_id == "" and root._networking != null:
			root._networking._broadcast({ "type": "husbandry_intent", "action": action.left(16), "args": args })
		return
	var pid := player_id if player_id != "" else str(root._registry.local_player_id)
	var why := act(pid, action, str(args.get("id", "")).left(MAX_ID))
	if why == "rate":
		return
	GameBus.system_message.emit("husbandry.ok.%s" % action if why == "" else "husbandry.refused.%s" % why, [], pid)
	_sync()

## Host: "" when `pid` did `action` on the animal `id`, else a `husbandry.refused` reason.
func act(pid: String, action: String, id: String) -> String:
	if pid == "" or not ACTIONS.has(action):
		return "bad_args"
	var now_s := float(mono_sec.call()) if mono_sec.is_valid() else Time.get_ticks_msec() / 1000.0
	if now_s - float(_last.get(pid, -1.0e12)) < Rules.num("gapSeconds"):
		return "rate"
	if _last.size() > 4096:
		_last.clear()
	_last[pid] = now_s
	adopt()
	if not records.has(id):
		return "not_yours"
	var rec: Dictionary = records[id]
	var owner := str(rec["owner"])
	if owner != pid and not (action == "collect" and _same_clan(owner, pid)):
		return "not_yours"
	var here: Variant = _pos(pid)
	if not (here is Vector3) or (here as Vector3).distance_to(root._creature.get_instance_position(id)) > Rules.num("reach"):
		return "far"
	match action:
		"stay":
			rec["stay"] = true
			rec["pos"] = root._creature.get_instance_pos(id)
			_apply_stay(id, rec)
		"follow":
			rec["stay"] = false
			_apply_stay(id, rec)
		"feed":
			return _feed(pid, id, rec)
		"collect":
			return _collect(pid, rec)
	return ""

func _feed(pid: String, id: String, rec: Dictionary) -> String:
	var now := _now()
	var species := str(rec["species"])
	var food := Rules.items(species, "food")
	if food.is_empty():
		return "no_food_taken"
	if Rules.is_young(rec, now):
		return "young"
	if bool(rec["primed"]):
		return "fed"
	var cooling := Rules.on_cooldown(rec, now)
	if cooling and bool(rec["fed"]):
		return "cooldown"
	var inv: Node = root._registry.get_inventory(pid)
	if inv == null or not _carries(inv, food):
		return "no_food"
	var mate := "" if cooling else _mate_of(id, rec, now)
	if mate != "" and _at_cap(pid):
		return "cap"
	if not inv.consume_items(food):
		return "no_food"
	if not bool(rec["fed"]):
		rec["produced"] = now   # the interval runs from the meal
	rec["fed"] = true
	rec["primed"] = true
	if mate != "":
		_breed(pid, id, mate, now)
	root._station_wiring.push_inventory(pid)
	return ""

static func _carries(inv: Node, counts: Dictionary) -> bool:
	for item: String in counts:
		if int(inv.get_item_count(item)) < int(counts[item]):
			return false
	return true

## The other fed adult of the same kind and feeder within reach, off cooldown.
func _mate_of(id: String, rec: Dictionary, now: float) -> String:
	var at: Vector3 = root._creature.get_instance_position(id)
	for other: String in records:
		var o: Dictionary = records[other]
		if other == id or str(o["species"]) != str(rec["species"]) or str(o["owner"]) != str(rec["owner"]):
			continue
		if bool(o["primed"]) and not Rules.is_young(o, now) and not Rules.on_cooldown(o, now) \
				and root._creature.get_instance_position(other).distance_to(at) <= Rules.num("reach"):
			return other
	return ""

func _at_cap(pid: String) -> bool:
	var own := 0
	var clan := 0
	for id: String in records:
		var owner := str(records[id]["owner"])
		if owner == pid:
			own += 1
			clan += 1
		elif _same_clan(owner, pid):
			clan += 1
	return records.size() >= int(Rules.num("total")) or own >= int(Rules.num("perOwner")) or clan >= int(Rules.num("perClan"))

func _breed(pid: String, id: String, mate: String, now: float) -> void:
	for parent in [id, mate]:
		records[parent]["primed"] = false
		records[parent]["bred"] = now
	var young := "creature_young_%d" % _next
	_next += 1
	var rec := _record(str(records[id]["species"]), pid, root._creature.get_instance_pos(id))
	rec["born"] = now
	rec["stay"] = bool(records[id]["stay"])
	records[young] = rec
	_place(young, rec)

func _collect(pid: String, rec: Dictionary) -> String:
	var now := _now()
	if Rules.is_young(rec, now):
		return "young"
	if not bool(rec["fed"]):
		return "hungry"
	if not Rules.is_due(rec, now):
		return "early"
	var inv: Node = root._registry.get_inventory(pid)
	var got := Rules.items(str(rec["species"]), "produce")
	if inv == null or (inv.has_method("can_add_items") and not inv.can_add_items(got)):
		return "full"
	for item: String in got:
		inv.add_item(item, int(got[item]))
	rec["fed"] = false
	rec["primed"] = false
	rec["produced"] = now
	WorkSkills.grant(root._registry, pid, WorkSkills.gather_row("animal"))
	Gathered.tell(pid, "farm", got)
	root._station_wiring.push_inventory(pid)
	return ""

# --- records and instances -------------------------------------------------------------------------------

static func _record(species: String, owner: String, pos: Dictionary) -> Dictionary:
	return { "species": species, "owner": owner, "stay": false, "pos": pos, "fed": false, "primed": false,
		"born": -1.0, "produced": 0.0, "bred": -1.0 }

func _on_tamed(_instance_id: String, _species: String, _player_id: String) -> void:
	if not root._is_client:
		adopt()
		_sync()

## Host: every live tame animal without a record gets one, while the world has room.
func adopt() -> void:
	for inst: Dictionary in root._creature.instances_view():
		var id := str(inst["instance_id"])
		var owner := str(inst.get("tamed_by", ""))
		if owner != "" and not records.has(id) and records.size() < int(Rules.num("total")):
			records[id] = _record(str(inst["creature_id"]), owner, root._creature.get_instance_pos(id))
			_applied[id] = true

## Stand the record's animal in the world and bind it.
func _place(id: String, rec: Dictionary) -> void:
	var res: Resource = GameData.CREATURES.get(str(rec["species"]), null)
	if res == null:
		return
	root._creature.apply_creature_pos(id, str(rec["species"]), "idle", rec["pos"], float(res.get("baseHp")))
	root._creature.mark_tamed(id, str(rec["owner"]))
	_applied[id] = true
	if root._creature_ai != null:
		root._creature_ai.on_companion_tamed(id, str(rec["owner"]))
	_apply_stay(id, rec)

func _apply_stay(id: String, rec: Dictionary) -> void:
	var inst: Dictionary = root._creature.instance_record(id)
	if inst.is_empty():
		return
	if bool(rec["stay"]):
		inst["stay"] = rec["pos"]
	else:
		inst.erase("stay")
	inst["scale"] = Rules.num("youngScale") if Rules.is_young(rec, _now()) else 1.0

## Host, once a second: restore missing instances, forget released animals, remember where each one is.
func maintain() -> void:
	adopt()
	for id: String in records.keys():
		var rec: Dictionary = records[id]
		var inst: Dictionary = root._creature.instance_record(id)
		if inst.is_empty():
			_place(id, rec)
			continue
		if str(inst.get("tamed_by", "")) != str(rec["owner"]):
			if _applied.has(id):
				records.erase(id)   # released: its owner's character was deleted
				continue
			_place(id, rec)
		if not bool(rec["stay"]):
			rec["pos"] = root._creature.get_instance_pos(id)
		_applied[id] = true
		_apply_stay(id, rec)

func tick(delta: float) -> void:
	_accum += delta
	if _accum < SYNC_SECONDS:
		return
	_accum = 0.0
	if root._creature == null:
		return
	if root._is_client:
		_apply_view()
		return
	maintain()
	_sync()

# --- what each machine is told ---------------------------------------------------------------------------

## What `pid` may see of every kept animal (never an owner's id).
func view_for(pid: String) -> Dictionary:
	var now := _now()
	var out: Dictionary = {}
	for id: String in records:
		var rec: Dictionary = records[id]
		var mine := str(rec["owner"]) == pid
		var young := Rules.is_young(rec, now)
		out[id] = { "species": str(rec["species"]), "young": young, "mine": mine,
			"clan": mine or _same_clan(str(rec["owner"]), pid), "stay": bool(rec["stay"]),
			"ready": Rules.is_due(rec, now), "wants": not young and not bool(rec["primed"]) and not Rules.items(str(rec["species"]), "food").is_empty() }
	return out

func _on_player_joined(_peer: int, player_id: String, _reconnected: bool) -> void:
	_players[player_id] = true
	_told.erase(player_id)

func _sync() -> void:
	if root._is_client:
		return
	view = view_for(str(root._registry.local_player_id))
	_apply_view()
	if root._networking == null:
		return
	for pid: String in _players.keys():
		var peer: int = root._registry.get_peer_id(pid)
		if peer == 0:   # gone: a return rejoins
			_players.erase(pid)
			_told.erase(pid)
			continue
		var theirs := view_for(pid)
		var sig := theirs.hash()
		if _told.get(pid) != sig:
			_told[pid] = sig
			root._networking.send_own_state(peer, { "husbandry": theirs })

func _on_own_state(data: Dictionary) -> void:
	if not root._is_client or not (data.get("husbandry", null) is Dictionary):
		return
	view = {}
	var sent: Dictionary = data["husbandry"]
	for id: Variant in sent.keys().slice(0, int(Rules.num("total"))):
		if sent[id] is Dictionary:
			view[str(id).left(MAX_ID)] = sent[id]
	_apply_view()

## This machine's creatures take the view: a young one is drawn small, mine are bound, and E knows the ready ones.
func _apply_view() -> void:
	var ready: Array = []
	var me := str(root._registry.local_player_id) if root._registry != null else ""
	for id: String in view:
		var e: Dictionary = view[id]
		var inst: Dictionary = root._creature.instance_record(id)
		if inst.is_empty():
			continue
		if root._is_client:
			inst["scale"] = Rules.num("youngScale") if bool(e.get("young", false)) else 1.0
			if bool(e.get("mine", false)) and me != "":
				root._creature.mark_tamed(id, me)
		if bool(e.get("ready", false)) and bool(e.get("clan", false)):
			ready.append({ "id": id, "pos": root._creature.get_instance_position(id) })
	Rules.ready = ready

# --- save ------------------------------------------------------------------------------------------------

func to_data() -> Dictionary:
	var out: Dictionary = {}
	for id: String in records:
		var rec: Dictionary = records[id].duplicate()
		rec["pos"] = WorldPos.pos_to_wire(rec["pos"])
		out[id] = rec
	return { "next": _next, "animals": out }

## A save is checked entry by entry: a bad one is dropped, an old save has none.
func load_record(data: Variant) -> void:
	records.clear()
	_applied.clear()
	if not (data is Dictionary) or not (data.get("animals", null) is Dictionary):
		return
	var next: Variant = data.get("next", 0)
	_next = maxi(0, int(next)) if (next is int or next is float) else 0
	for id: Variant in (data["animals"] as Dictionary):
		var e: Variant = data["animals"][id]
		if records.size() >= int(Rules.num("total")) or not (e is Dictionary) or str(id).length() > MAX_ID:
			continue
		var species := str(e.get("species", ""))
		var owner := str(e.get("owner", ""))
		if not GameData.CREATURES.has(species) or owner == "" or owner.length() > 64 or not WorldPos.is_wire(e.get("pos", null)):
			continue
		var rec := _record(species, owner, WorldPos.pos_from_wire(e["pos"]))
		for k in ["stay", "fed", "primed"]:
			rec[k] = bool(e.get(k, false)) if e.get(k, false) is bool else false
		for k in ["born", "produced", "bred"]:
			var v: Variant = e.get(k, rec[k])
			if (v is float or v is int) and is_finite(float(v)):
				rec[k] = float(v)
		records[str(id)] = rec
