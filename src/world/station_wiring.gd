extends "res://src/core/wiring.gd"
## Station wiring (Phase 268) — a station item placed from the hotbar and a placed station picked up again.
##
## Every placement and pick-up is a `station_intent` the host decides: the host's own player emits it here, a
## client's travels to the host (net_packets binds the sender), and the result is a `station_resolved` the host turns
## into a notice. A chest or door goes on through `ChestWiring.place_for`, a bed through the bed's own intent, and
## every other type is paid for here. The host then tells every client about the station (`station_added`,
## `station_gone`), so a placement shows on the other machines without waiting for a snapshot.
##
##   IN  : station_intent(action, args, player_id)    "place" {item, ox, oy, oz, rot}, "pick_up" {id}
##   OUT : station_resolved(player_id, action, ok, reason)

const StationRules := preload("res://src/world/station_rules.gd")
const ChestRules := preload("res://src/world/chest_rules.gd")
const ChestWiringScript := preload("res://src/world/chest_wiring.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## Placed stations one player may own at once, and in all: a client cannot grow the station list (and the O(n)
## blocker scan) without bound, even with the items to pay.
const MAX_STATIONS_PER_PLAYER := 64
const MAX_STATIONS := 4096
## Seconds between two pick-ups of one player.
const PICK_GAP_SEC := 0.25
## The reasons a notice exists for (`placing.refused.<reason>`); anything else is shown as `blocked`.
const REASONS := ["bad_args", "no_item", "far", "blocked", "cap", "not_owner", "clan_role", "no_station", "full", "no_fuel", "fuel_full"]

var _last_place: Dictionary = {}
var _last_pick: Dictionary = {}
## Host: true while a bed placement is resolving, whose own notice (`bed_resolved`) tells the player.
var _quiet: bool = false
## Host: `(pid) -> Vector3 or null`, where the host knows a player stands (default: ChestWiring.player_pos).
var position_of: Callable = Callable()

func _pos(pid: String) -> Variant:
	if position_of.is_valid():
		return position_of.call(pid)
	return root._chest_wiring.player_pos(pid)

## After every slice exists: the player's ghost judges a placement as the host judges this player.
func attach() -> void:
	if root._player != null and root._registry != null:
		root._player.local_player_id = str(root._registry.local_player_id)

func _connect_all() -> void:
	connect_bus(GameBus.station_intent, _on_intent)
	connect_bus(GameBus.station_resolved, _on_resolved)
	connect_bus(GameBus.station_placed, _on_station_placed)
	connect_bus(GameBus.station_removed, _on_station_removed)
	connect_bus(GameBus.station_synced, _on_station_synced)
	connect_bus(GameBus.player_joined, _on_player_joined)
	connect_bus(GameBus.clans_changed, _on_clans_changed)

# --- intents ---------------------------------------------------------------------------------------------

## A client forwards its own intent (the host binds who sent it); the host resolves its own player's and a peer's.
func _on_intent(action: String, args: Dictionary, player_id: String) -> void:
	if root._is_client:
		if player_id == "" and root._networking != null:
			root._networking._broadcast({ "type": "station_intent", "action": action.left(16), "args": args })
		return
	var pid := player_id if player_id != "" else str(root._registry.local_player_id)
	_quiet = false
	var why := resolve(action, args, pid)
	GameBus.station_resolved.emit(pid, action, why == "", why)

## The host's answer to one intent: "" when it was done, else a reason (REASONS).
func resolve(action: String, args: Dictionary, pid: String) -> String:
	if pid == "":
		return "bad_args"
	match action:
		"place":
			var off := Vector3.ZERO
			for i in 3:
				var v: Variant = args.get(["ox", "oy", "oz"][i], null)
				if not ((v is float or v is int) and is_finite(float(v))):
					return "bad_args"
				off[i] = float(v)
			return place_for(pid, str(args.get("item", "")).left(64), off, StationRules.clean_rotation(args.get("rot", 0)))
		"fuel":   # Phase 350
			return root._light_wiring.fuel(pid, str(args.get("id", "")).left(32))
		"pick_up":
			return pick_up(pid, str(args.get("id", "")).left(32))
	return "bad_args"

## Host: place the station `item_id` places for `pid`, at `offset` from where the host knows them to stand,
## turned `rot` quarter turns. One item is consumed; without it the placement is refused.
func place_for(pid: String, item_id: String, offset: Vector3, rot: int) -> String:
	var type := StationRules.type_for_item(item_id)
	if type == "" or not offset.is_finite():
		return "bad_args"
	var inv: Node = root._registry.get_inventory(pid)
	if inv == null or int(inv.get_item_count(item_id)) < 1:
		return "no_item"
	if owned_count(pid) >= MAX_STATIONS_PER_PLAYER or root._station.get_all_stations().size() >= MAX_STATIONS:
		return "cap"
	var st: Node = root._station
	st.placing_owner = pid
	st.placing_rotation = rot
	var why := ""
	if root._bed != null and type == root._bed.station_type():
		_quiet = true   # the bed tells its own placer (`bed_resolved`)
		var before: int = st.next_id()
		GameBus.bed_place_intent.emit(offset, pid)
		why = "" if st.next_id() > before else "blocked"
	elif ChestRules.is_lock_type(type):
		why = _chest_reason(str(root._chest_wiring.place_for(pid, type, offset)))
	else:
		why = _place_paid(pid, type, item_id, offset, inv)
	st.placing_owner = ""
	st.placing_rotation = 0
	if why == "":
		push_inventory(pid)
	return why

## A chest or door refusal (ChestWiring's codes) in this wiring's reasons.
static func _chest_reason(code: String) -> String:
	match code:
		"", "far", "bad_args", "cap":
			return code
		"rate":
			return "rate"
		"no_stock":
			return "no_item"
	return "blocked"

## Host: any station type that is not a chest, a door or a bed: the rate, reach and blocker checks, then one
## item paid and the station placed.
func _place_paid(pid: String, type: String, item_id: String, offset: Vector3, inv: Node) -> String:
	var here: Variant = _pos(pid)
	var why := ChestWiringScript.placement_check(_last_place, pid, offset, here, Time.get_ticks_msec() / 1000.0)
	if why != "":
		return why
	var target: Vector3 = root._station.snap_to_grid((here as Vector3) + offset)
	var refusal: String = root._station.place_refusal(type, target, inv, pid)
	if refusal != "":
		return "no_item" if refusal.begins_with("no_placement_item") else "blocked"
	if not inv.consume_items({ item_id: 1 }):
		return "no_item"
	if root._station.place_station(type, target) == "":
		inv.add_item(item_id, 1)
		return "blocked"
	return ""

## How many placed stations `pid` owns. A chest or door they placed for a clan they have left is not theirs to
## take down, so it does not count against them (Phase 391).
func owned_count(pid: String) -> int:
	var n := 0
	for s: Dictionary in root._station.get_all_stations():
		if str(s.get("owner", "")) == pid and _lock_refusal(str(s["id"]), pid) != "not_owner":
			n += 1
	return n

## Phase 391 — a chest's or door's own answer to a pick-up (`ChestSlice.pickup_refusal`: a clan's belongs to the
## clan, not its placer), or null for a station that is neither.
func _lock_refusal(station_id: String, pid: String) -> Variant:
	if root._chests == null or not root._chests.has_lock(station_id):
		return null
	return root._chests.pickup_refusal(pid, station_id)

## Why `pid`, standing at `here` (null when unknown), may not pick up the station `st`: "" when they may.
## `lock` is a chest's or door's own answer (`_lock_refusal`), which replaces the placer rule; null for the rest.
static func pickup_refusal(st: Dictionary, pid: String, here: Variant, reach: float, lock: Variant = null) -> String:
	if st.is_empty():
		return "no_station"
	if lock is String:
		if lock != "":
			return lock
	else:
		var owner := str(st.get("owner", ""))
		if owner == "" or owner != pid:
			return "not_owner"
	if not (here is Vector3) or (here as Vector3).distance_to(st["position"]) > reach:
		return "far"
	return ""

## Host: the owner of `station_id` (for a clan's chest or door, a member whose role allows it), within reach,
## takes it down and gets its item back. A chest spills what it holds (ChestsAndDoors' `spillsOnDestroy`: `station_removed` -> `ChestSlice.forget`).
func pick_up(pid: String, station_id: String) -> String:
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last_pick.get(pid, -1.0e12)) < PICK_GAP_SEC:
		return "rate"
	_last_pick[pid] = now
	if _last_pick.size() > 4096:
		_last_pick.clear()
	var st: Dictionary = root._station.get_station(station_id)
	var why := pickup_refusal(st, pid, _pos(pid), StationRules.pickup_reach(), _lock_refusal(station_id, pid))
	if why != "":
		return why
	var item: String = root._station.placement_item(str(st["type"]))
	var refund: bool = root._light_wiring == null or root._light_wiring.gives_item_back(str(st["type"]))   # Phase 350
	var inv: Node = root._registry.get_inventory(pid)
	if item == "" or inv == null:
		return "bad_args"
	if refund and not inv.can_add_items({ item: 1 }):
		return "full"
	root._station.remove_station(station_id)
	if refund:
		inv.add_item(item, 1)
	push_inventory(pid)
	return ""

func push_inventory(pid: String) -> void:
	if pid == "" or pid == str(root._registry.local_player_id):
		return
	var inv: Node = root._registry.get_inventory(pid)
	if inv != null and inv.has_method("get_contents"):
		GameBus.inventory_synced.emit(pid, inv.get_contents(), inv.get_durability_data())

## Host: the notice for a result (none for a rate refusal or a bed, which tells its own placer), and the placer's
## machine is told which station it placed (its tutorial counts it).
func _on_resolved(player_id: String, action: String, ok: bool, reason: String) -> void:
	if root._is_client or player_id == "":
		return
	if not (_quiet and action == "place") and reason != "rate":
		var key := "placing.ok.%s" % action if ok else "placing.refused.%s" % (reason if REASONS.has(reason) else "blocked")
		GameBus.system_message.emit(key, [], player_id)
	_quiet = false

# --- the stations on every machine -----------------------------------------------------------------------

## Phase 376 — the local player's own placed stations, the bed apart (`bed_synced` tells where that is):
## [{ type, pos: {chunk, local} }]. `_own_rev` moves when the list does.
var _own: Array = []
var _own_rev: int = 0
## Host: what each remote player was last told, and whether a station came or went since.
var _own_sent: Dictionary = {}
var _own_dirty: bool = true

func own_stations() -> Array:
	return _own

func own_revision() -> int:
	return _own_rev

## Host: a player who left a clan no longer owns what they placed for it: the lists are looked at again (Phase 391).
func _on_clans_changed() -> void:
	_own_dirty = true

## Host: { player id: [wire entry] } of every placed station but the beds, and but the chests and doors placed for
## a clan their placer has left (as `owned_count`).
func _owned_by_player() -> Dictionary:
	var out: Dictionary = {}
	var bed := str(root._station._bed_rules().get("stationType", ""))
	for e: Dictionary in root._station.get_station_data():
		var owner := str(e.get("owner", ""))
		if owner == "" or str(e["type"]) == bed or _lock_refusal(str(e["id"]), owner) == "not_owner":
			continue
		if not out.has(owner):
			out[owner] = []
		if (out[owner] as Array).size() < MAX_STATIONS_PER_PLAYER:
			out[owner].append({ "type": str(e["type"]), "position": e["position"] })
	return out

## Host, once a second (PeerWiring's flush): tell each remote player online their own stations when that list changed
## or they just joined, on the owner-only channel. Nobody is told another player's.
func push_own_views() -> void:
	if root._is_client or root._station == null or root._registry == null:
		return
	var online: Array = root._registry.get_online_player_ids()
	for pid: String in _own_sent.keys():
		if not online.has(pid):
			_own_sent.erase(pid)
	var local := str(root._registry.local_player_id)
	var waiting := online.filter(func(p: String) -> bool: return p != local and not _own_sent.has(p) and root._registry.get_peer_id(p) != 0)
	if not _own_dirty and waiting.is_empty():
		return
	var lists := _owned_by_player()
	if _own_dirty:
		_own_dirty = false
		_adopt_own(lists.get(local, []))
	if root._networking == null or not root._networking.is_host():
		return
	for pid: String in online:
		var peer: int = root._registry.get_peer_id(pid)
		if pid == local or peer == 0:
			continue
		var list: Array = lists.get(pid, [])
		if _own_sent.has(pid) and _own_sent[pid] == list:
			continue
		_own_sent[pid] = list
		root._networking.send_own_state(peer, { "own_stations": list })

## A new connection knows nothing yet, even one that came back within a second.
func _on_player_joined(_peer: int, player_id: String, _reconnected: bool) -> void:
	_own_sent.erase(player_id)

func _adopt_own(entries: Array) -> void:
	var list: Array = []
	for e: Variant in entries.slice(0, MAX_STATIONS_PER_PLAYER):
		if not (e is Dictionary) or not WorldPos.is_wire(e.get("position", null)):
			continue
		var type := str(e.get("type", "")).left(32)
		if StationRules.station_types().has(type) or root._station.placeable_station_types().has(type):
			list.append({ "type": type, "pos": WorldPos.pos_from_wire(e["position"]) })
	if list != _own:
		_own = list
		_own_rev += 1

## Phase 376 — the world map draws this player's stations and bed, the minimap the bed alone.
func attach_map(map: Control, minimap: Control) -> void:
	map.own_places = own_places
	map.own_places_rev = func() -> Array: return [_own_rev, root._bed_wiring.own_bed().hash()]
	minimap.bed_of = func() -> Dictionary: return root._bed_wiring.own_bed()

## What the map marks: [{ type, item (its icon's), pos, bed }], the bed last so it is drawn over the rest.
func own_places() -> Array:
	var out: Array = []
	for s: Dictionary in _own:
		out.append({ "type": s["type"], "item": root._station.placement_item(s["type"]), "pos": s["pos"], "bed": false })
	var bed: Dictionary = root._bed_wiring.own_bed()
	if not bed.is_empty():
		var type := str(root._station._bed_rules().get("stationType", ""))
		out.append({ "type": type, "item": root._station.placement_item(type), "pos": bed, "bed": true })
	return out

## Host: a station stood up: every client gets it (without its owner: a client sees public handles only), and
## a remote placer's machine is told it was theirs.
func _on_station_placed(station_id: String, type: String, _position: Vector3) -> void:
	if root._is_client:
		return
	_own_dirty = true
	var owner := str(root._station.get_station(station_id).get("owner", ""))
	if owner != "" and owner == str(root._registry.local_player_id):
		GameBus.station_placed_by_me.emit(station_id, type)
	if root._networking == null or not root._networking.has_method("_broadcast"):
		return
	var entry: Dictionary = root._station.station_entry(station_id, false)
	if entry.is_empty():
		return
	root._networking._broadcast({ "type": "station_added", "station": entry })
	if owner != "" and owner != str(root._registry.local_player_id):
		var peer: int = root._registry.get_peer_id(owner)
		if peer != 0:
			root._networking.send_own_state(peer, { "station_placed": station_id })

## Phase 350 — a station's record changed (a light lit or fed): clients get it again.
func rebroadcast(station_id: String) -> void:
	if root._is_client or root._networking == null or not root._networking.has_method("_broadcast"):
		return
	var entry: Dictionary = root._station.station_entry(station_id, false)
	if not entry.is_empty():
		root._networking._broadcast({ "type": "station_added", "station": entry })

func _on_station_removed(station_id: String) -> void:
	_own_dirty = true
	if root._is_client or root._networking == null or not root._networking.has_method("_broadcast"):
		return
	root._networking._broadcast({ "type": "station_gone", "id": station_id })

## Client: the host added (`entry` is a station's wire entry) or removed (`entry` is `{id}`) a station.
func _on_station_synced(action: String, entry: Dictionary) -> void:
	if not root._is_client:
		return
	if action == "add":
		root._station.apply_station_entry(entry)
	elif action == "remove":
		root._station.drop_synced(str(entry.get("id", "")).left(32))

## Client: the host's view of this player says it placed `station_placed`: the local tutorial hears of it.
func apply_own_view(data: Dictionary) -> void:
	if root._is_client and data.get("own_stations", null) is Array:
		_adopt_own(data["own_stations"])   # Phase 376
	var id := str(data.get("station_placed", "")).left(32)
	if id == "" or not root._is_client:
		return
	var st: Dictionary = root._station.get_station(id)
	if not st.is_empty():
		GameBus.station_placed_by_me.emit(id, str(st["type"]))
