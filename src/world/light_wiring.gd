extends "res://src/core/wiring.gd"
## Phase 350 — light in the dark. The host lights a placed torch or lantern, feeds a campfire, burns the torch in a
## player's hand down and tells a night hunter where the lit fires are; everything a placed light is lives in its
## station record (`until`), so it saves, snapshots and reaches clients with the station. Burn-out is read from the
## world clock: nothing ticks per frame, and the held torch is looked at once a second. A rendering machine draws
## the light through `LightPool`.

const LightRules := preload("res://src/world/light_rules.gd")
const LightPool := preload("res://src/world/light_pool.gd")
const StationRules := preload("res://src/world/station_rules.gd")

const BURN_SECONDS := 1.0
const FUEL_GAP_SEC := 0.25
## Players whose part-burnt torch is remembered.
const MAX_BURNING := 4096

var pool: Node3D = null
## Host: player id -> in-game days the torch in their hand has burnt (saved with the world).
var _used: Dictionary = {}
## Host: player id -> the world time their held torch was last looked at.
var _seen: Dictionary = {}
var _last_fuel: Dictionary = {}
var _accum := 0.0
## Test seams: `() -> float` world days, `(pid) -> Vector3 or null`, `() -> float` monotonic seconds.
var days: Callable = Callable()
var position_of: Callable = Callable()
var mono_sec: Callable = Callable()

func attach() -> void:
	if root._station != null:
		root._station.stands_in = self.stands_in
	if root._creature_ai != null:
		root._creature_ai.fires = self.repelling_fires
	if not root._is_server and DisplayServer.get_name() != "headless":
		pool = LightPool.new()
		pool.name = "LightPool"
		pool.sources = self.sources
		pool.daylight = self.daylight
		root._station.add_child(pool)

func _connect_all() -> void:
	connect_bus(GameBus.station_placed, _on_station_placed)

func _now() -> float:
	return float(days.call()) if days.is_valid() else root._clock.time_days

func _pos(pid: String) -> Variant:
	return position_of.call(pid) if position_of.is_valid() else root._chest_wiring.player_pos(pid)

## Host: a light stood up. A torch placed from the hand keeps what it already burnt.
func _on_station_placed(station_id: String, type: String, _position: Vector3) -> void:
	var row := LightRules.of(type)
	if row.is_empty() or root._is_client:
		return
	var owner := str(root._station.get_station(station_id).get("owner", ""))
	var used := 0.0
	if LightRules.is_consumable(row):
		used = float(_used.get(owner, 0.0))
		_used.erase(owner)
	root._station.set_until(station_id, LightRules.placed_until(row, _now(), used))
	root._station_wiring.rebroadcast(station_id)

## Host: the item to feed `row` with: the one in the hand when it burns, else the first fuel in the pack.
func _fuel_item(pid: String, row: Dictionary, inv: Node) -> String:
	var held := str(root._held_item_wiring.held_of(pid)) if root._held_item_wiring != null else ""
	if LightRules.hours_of(row, held) > 0.0 and int(inv.get_item_count(held)) >= 1:
		return held
	for item: String in (row.get("fuel", {}) as Dictionary):
		if int(inv.get_item_count(item)) >= 1:
			return item
	return ""

## Host: `pid` feeds the fire `station_id`; "" when done, else a `placing.refused` reason.
func fuel(pid: String, station_id: String) -> String:
	var now_s := float(mono_sec.call()) if mono_sec.is_valid() else Time.get_ticks_msec() / 1000.0
	if now_s - float(_last_fuel.get(pid, -1.0e12)) < FUEL_GAP_SEC:
		return "rate"
	_last_fuel[pid] = now_s
	if _last_fuel.size() > MAX_BURNING:
		_last_fuel.clear()
	var st: Dictionary = root._station.get_station(station_id)
	var row := LightRules.of(str(st.get("type", "")))
	if st.is_empty() or not bool(row.get("refuel", false)):
		return "no_station"
	var owner := str(st.get("owner", ""))
	if owner != "" and owner != pid and not (root._clans != null and root._clans.same_clan(owner, pid)):
		return "not_owner"
	var here: Variant = _pos(pid)
	if not (here is Vector3) or (here as Vector3).distance_to(st["position"]) > StationRules.pickup_reach():
		return "far"
	var inv: Node = root._registry.get_inventory(pid)
	var item := "" if inv == null else _fuel_item(pid, row, inv)
	if item == "":
		return "no_fuel"
	var until := LightRules.fuelled(float(st.get("until", 0.0)), _now(), LightRules.hours_of(row, item))
	if until < 0.0:
		return "fuel_full"
	if not inv.consume_items({ item: 1 }):
		return "no_fuel"
	root._station.set_until(station_id, until)
	root._station_wiring.rebroadcast(station_id)
	root._station_wiring.push_inventory(pid)
	return ""

## Whether picking up a placed `type` gives its item back: a torch is used up once it has been stood alight.
func gives_item_back(type: String) -> bool:
	return not LightRules.is_consumable(LightRules.of(type))

# --- the torch in the hand --------------------------------------------------------------------------------

func tick(delta: float) -> void:
	_accum += delta
	if _accum < BURN_SECONDS or root._is_client or root._registry == null or root._held_item_wiring == null:
		return
	_accum = 0.0
	burn_held(root._registry.get_online_player_ids())

## Host: charge each online player's held torch the world time since it was last looked at; a spent one is taken.
func burn_held(player_ids: Array) -> void:
	var now := _now()
	for pid: String in _seen.keys():
		if not player_ids.has(pid):
			_seen.erase(pid)   # offline time burns nothing
	for pid: String in player_ids:
		var item := str(root._held_item_wiring.held_of(pid))
		var row := LightRules.of_item(item)
		if not LightRules.is_consumable(row):
			_seen.erase(pid)
			continue
		if _seen.has(pid):
			var used := float(_used.get(pid, 0.0)) + maxf(now - float(_seen[pid]), 0.0)
			if used >= LightRules.hours_of(row, item) / 24.0:
				var inv: Node = root._registry.get_inventory(pid)
				if inv != null and inv.consume_items({ item: 1 }):
					root._station_wiring.push_inventory(pid)
					GameBus.system_message.emit("light.torch_spent", [], pid)
				used = 0.0
			if _used.has(pid) or _used.size() < MAX_BURNING:
				_used[pid] = used
		_seen[pid] = now

func to_data() -> Dictionary:
	return _used.duplicate()

## The saved part-burnt torches; anything that is no sensible burn is dropped.
func load_record(world: Dictionary) -> void:
	_used.clear()
	var data: Variant = world.get("lights", {})
	if not (data is Dictionary):
		return
	for pid: Variant in data:
		var v: Variant = data[pid]
		if pid is String and (v is float or v is int) and is_finite(float(v)) and float(v) > 0.0 and _used.size() < MAX_BURNING:
			_used[(pid as String).left(64)] = minf(float(v), LightRules.max_fuel_hours() / 24.0)

# --- what the other systems ask ---------------------------------------------------------------------------

## A lit campfire is a hearth to cooking.
func stands_in(station: Dictionary, type: String) -> bool:
	var row := LightRules.of(str(station.get("type", "")))
	return str(row.get("cooks", "")) == type and LightRules.is_lit(float(station.get("until", 0.0)), _now())

## [{ position, radius }] of the lit fires night hunters stay out of.
func repelling_fires() -> Array:
	var out: Array = []
	for s: Dictionary in root._station.get_all_stations():
		var row := LightRules.of(str(s.get("type", "")))
		if bool(row.get("repels", false)) and LightRules.is_lit(float(s.get("until", 0.0)), _now()):
			out.append({ "position": s["position"], "radius": float(row.get("radius", 0.0)) })
	return out

# --- drawing ----------------------------------------------------------------------------------------------

## How much daylight there is where the camera looks from (0 night .. 1 day), the sun's own level.
func daylight() -> float:
	var at: Vector3 = root._player.get_position() if root._player != null else Vector3.ZERO
	var lat: float = root.TerrainSlice.latitude_at(at.z)
	return root.WorldClock.daylight_level(root._clock.sun_elevation_at(lat))

## Every lit light on this machine: [{ key, position (logical), radius, color, energy, flicker }].
func sources() -> Array:
	var out: Array = []
	var now: float = _now()
	for s: Dictionary in root._station.get_all_stations():
		var row := LightRules.of(str(s.get("type", "")))
		if not row.is_empty() and LightRules.is_lit(float(s.get("until", 0.0)), now):
			out.append(_source(str(s["id"]), row, s["position"]))
	if root._held_item_wiring != null:
		for h: Dictionary in root._held_item_wiring.holders():
			var row := LightRules.of_item(str(h["item"]))
			var at: Variant = root._character.get_character_position(str(h["instance"]))
			if not row.is_empty() and at is Vector3:
				out.append(_source("held:%s" % h["instance"], row, (at as Vector3) + Vector3(0.0, 0.7, 0.0)))
	return out

static func _source(key: String, row: Dictionary, position: Vector3) -> Dictionary:
	var c: Array = row.get("color", [1.0, 1.0, 1.0])
	return { "key": key, "position": position + Vector3(0.0, float(row.get("height", 0.5)), 0.0),
		"radius": float(row.get("radius", 0.0)), "color": Color(float(c[0]), float(c[1]), float(c[2])),
		"energy": float(row.get("energy", 1.0)), "flicker": float(row.get("flicker", 0.0)), "fire": bool(row.get("burns", false)) }
