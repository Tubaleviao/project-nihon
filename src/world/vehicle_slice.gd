extends Node
## Phase 234 — boats: a raft and a boat a player places on water deeper than the vehicle's draft, boards and drives.
## The fabric decides the kinds (`VehicleRules`); this slice is the host's record of which vehicle is where, who
## sits in which seat, and its durability.
##
##   IN  : vehicle_intent(action, args, player_id)   player_left(player_id)
##   OUT : vehicle_resolved(player_id, action, ok, reason)   vehicle_changed(vehicle_id, entry)
##
## A refusal is a key from `REASONS` (`vehicle.refuse.<code>` in the catalog) or one of `SILENT` (a notice the
## caller words itself). The host steps each driven vehicle toward its driver's reported position at most at the
## kind's `waterSpeed` times dt, never onto water shallower than its draft, so a vehicle beaches; a passenger left
## further than the board reach from their seat is taken off (`validate_riders`). No client sends a vehicle's
## position: the driver's own position report is the only input to the drive.

const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

const REASONS := ["on_land", "too_shallow", "full", "out_of_reach", "not_owner", "occupied"]
const SILENT := ["bad_args", "no_item", "rate", "cap", "not_aboard", "pack_full", "downed", "already_aboard"]
## Seconds between two intents of one player.
const INTENT_GAP_SEC := 0.25
const MAX_VEHICLES := 1024
## Metres within which a vehicle holds still under its driver: no twitch toward tiny offsets of the reported position
## (a float32 scene position far from the origin is rounded by up to about 0.125 m an axis).
const DRIVE_DEADBAND := 0.25
const MAX_PER_PLAYER := 8
## Metres between two seats along the hull.
const SEAT_SPACING_M := 1.0
## The most a rider may differ in height from their seat (metres) and still be in reach.
const MAX_STEP_M := 8.0
## How fast (radians per second) a hull turns toward its travel: a driver who doubles back swings the boat round instead of
## flipping it, so an aft seat never jumps.
const TURN_RATE := 1.0
const MESH_SIZE := { "raft": Vector3(2.0, 0.3, 3.0), "boat": Vector3(2.5, 0.6, 5.0) }

var is_host := true
var render_visuals := false

## Facts from the wiring (or a test). `(x, z) -> float`: the water surface, the depth of water and the ground
## height at a point.
var depth_at: Callable = Callable()
var level_at: Callable = Callable()
## `(player_id) -> Variant`: the player's Vector3 position, or null.
var player_pos: Callable = Callable()
## `(a, b) -> bool`: whether two players share a clan.
var same_clan: Callable = Callable()
## `(player_id) -> Node`: the player's inventory (InventorySlice), or null.
var inventory_of: Callable = Callable()
## `() -> String`: the id of the player on this machine, "" when none.
var local_player_id: Callable = Callable()
## `(player_id)`: called before a player takes a seat (the wiring dismounts them from a creature).
var before_board: Callable = Callable()
## `(player_id) -> bool`: whether the player's body is downed (a downed rider may not board or stay aboard).
var rider_downed: Callable = Callable()
## `() -> float` monotonic seconds. Test seam.
var mono_sec: Callable = Callable()

## vehicle_id -> {id, kind, owner, pos: WorldPos record {chunk, local}, heading: float, durability: float, seats: Array};
## seats are player ids, "" when empty, seat 0 the driver. The bow points along (-sin heading, 0, -cos heading) in x
## and z; the helm is at `pos` and every later seat sits aft of it (`seat_offset`). `pos` is a record, not a Vector3,
## because a Vector3 is float32: at ~1e6 m a 0.1 m step would be lost.
var _vehicles: Dictionary = {}
## player_id -> vehicle_id, for everyone aboard.
var _aboard: Dictionary = {}
var _last_intent: Dictionary = {}
var _next_id := 1
var _offset := Vector3.ZERO
## The scene's origin chunk (`shift_scene_to_origin`): meshes are placed from it exactly, never via an absolute float32.
var _origin_chunk := Vector2i.ZERO
var _meshes: Dictionary = {}

func _ready() -> void:
	GameBus.vehicle_intent.connect(_on_intent)
	GameBus.player_left.connect(_on_player_left)

# ---------------------------------------------------------------------------
# Facts
# ---------------------------------------------------------------------------

func _depth(x: float, z: float) -> float:
	return float(depth_at.call(x, z)) if depth_at.is_valid() else 0.0

func _level(x: float, z: float) -> float:
	return float(level_at.call(x, z)) if level_at.is_valid() else 0.0

func _player_pos(pid: String) -> Variant:
	return player_pos.call(pid) if player_pos.is_valid() else null

func _inventory(pid: String) -> Variant:
	return inventory_of.call(pid) if inventory_of.is_valid() else null

func _same_clan(a: String, b: String) -> bool:
	return same_clan.is_valid() and bool(same_clan.call(a, b))

func _now() -> float:
	return float(mono_sec.call()) if mono_sec.is_valid() else Time.get_ticks_msec() / 1000.0

func _gate(player_id: String) -> bool:
	var now := _now()
	if now - float(_last_intent.get(player_id, -1.0e12)) < INTENT_GAP_SEC:
		return false
	_last_intent[player_id] = now
	return true

## A rider position as an exact record: a `{chunk: Vector2i, local: Vector3}` Dictionary is taken as is, a Vector3
## (tests, legacy) is converted. Either must have finite components: the value can come from a peer's position report,
## so anything else is no position. {} when neither.
static func rider_record(me: Variant) -> Dictionary:
	if me is Dictionary:
		var d: Dictionary = me
		if d.get("chunk") is Vector2i and d.get("local") is Vector3 and _is_finite_vec(d["local"]):
			return d
		return {}
	if me is Vector3 and _is_finite_vec(me):
		return WorldPos.from_world((me as Vector3).x, (me as Vector3).y, (me as Vector3).z)
	return {}

static func _is_finite_vec(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)

## Whether the rider (an exact `{chunk, local}` record, or a Vector3 converted by `rider_record`) is within reach of the
## record `at`. The offset is taken exactly (`WorldPos.offset_between`), so the answer holds however far from the origin.
static func _in_reach(rider: Variant, at: Dictionary) -> bool:
	var rec := rider_record(rider)
	if rec.is_empty():
		return false
	var off := WorldPos.offset_between(rec, at)
	return Vector2(off.x, off.z).length() <= VehicleRules.board_reach() and absf(off.y) <= MAX_STEP_M

## A record's absolute x and z in metres as 64-bit floats (a Vector2 is float32 and loses 0.25 m at 3e6 m).
static func abs_x(rec: Dictionary) -> float:
	return float((rec["chunk"] as Vector2i).x) * WorldPos.CHUNK_METERS + float((rec["local"] as Vector3).x)

static func abs_z(rec: Dictionary) -> float:
	return float((rec["chunk"] as Vector2i).y) * WorldPos.CHUNK_METERS + float((rec["local"] as Vector3).z)

## A position record from save or wire data: the `{chunk, local}` form, or a legacy absolute [x, y, z] array. {} when
## neither, or when a value is not finite.
static func record_of(data: Variant) -> Dictionary:
	var rec: Dictionary = WorldPos.pos_from_wire(data)
	if rec.is_empty() and data is Array and (data as Array).size() >= 3:
		var a: Array = data
		var x := float(a[0])
		var y := float(a[1])
		var z := float(a[2])
		if is_finite(x) and is_finite(y) and is_finite(z) and absf(x) < WorldPos.WIRE_LIMIT and absf(z) < WorldPos.WIRE_LIMIT:
			rec = WorldPos.from_world(x, y, z)
	return rec

## The vehicle's position record (a copy; {} when unknown).
func world_record(vid: String) -> Dictionary:
	if not _vehicles.has(vid):
		return {}
	return (_vehicles[vid]["pos"] as Dictionary).duplicate()

static func _occupied_count(v: Dictionary) -> int:
	var n := 0
	for s: Variant in v.get("seats", []):
		if str(s) != "":
			n += 1
	return n

func _is_downed(pid: String) -> bool:
	return rider_downed.is_valid() and bool(rider_downed.call(pid))

## Offset from the helm to seat `idx` for a vehicle facing `heading`: aft, against the bow direction.
static func seat_offset(heading: float, idx: int) -> Vector3:
	return Vector3(sin(heading), 0.0, cos(heading)) * SEAT_SPACING_M * float(idx)

func _owned_count(owner: String) -> int:
	var n := 0
	for vid: String in _vehicles:
		if str(_vehicles[vid].get("owner", "")) == owner:
			n += 1
	return n

# ---------------------------------------------------------------------------
# Placing and refusals
# ---------------------------------------------------------------------------

## Why a vehicle of `kind` cannot be put at `at` ("" when it can): on land (no water), or water shallower than
## the kind's draft.
func place_refusal(kind: String, at: Vector3) -> String:
	return refusal_at(kind, at.x, at.z)

## `place_refusal` at absolute x and z in metres, as 64-bit floats (exact far from the origin).
func refusal_at(kind: String, x: float, z: float) -> String:
	var sp := VehicleRules.spec(kind)
	if sp.is_empty():
		return "bad_args"
	var d := _depth(x, z)
	if is_nan(d) or d <= 0.0:
		return "on_land"
	if d < float(sp.get("draftMetres", 0.0)):
		return "too_shallow"
	return ""

## Put a vehicle of `kind` owned by `owner` at `at` (y follows the water level). Returns its id, or "" when refused
## (water, caps). `durability` < 0 means a new vehicle. `at` is split into a record first: it is a float32 Vector3, so
## a far position should come in as an exact record through `place_record`.
func place(owner: String, kind: String, at: Vector3, heading: float, durability := -1.0) -> String:
	if not is_finite(at.x) or not is_finite(at.z) or not is_finite(heading):
		return ""
	return place_record(owner, kind, WorldPos.from_world(at.x, 0.0, at.z), heading, durability)

## Put a vehicle of `kind` owned by `owner` at the exact `{chunk, local}` record `rec` (y follows the water level).
## Returns its id, or "" when refused (bad kind or record, water, caps). `durability` < 0 means a new vehicle.
func place_record(owner: String, kind: String, rec: Dictionary, heading: float, durability := -1.0) -> String:
	var sp := VehicleRules.spec(kind)
	if sp.is_empty() or rider_record(rec).is_empty() or not is_finite(heading):
		return ""
	if _vehicles.size() >= MAX_VEHICLES or _owned_count(owner) >= MAX_PER_PLAYER:
		return ""
	var x := abs_x(rec)
	var z := abs_z(rec)
	if refusal_at(kind, x, z) != "":
		return ""
	var max_dur := float(sp.get("durability", 0.0))
	var dur := max_dur if durability < 0.0 else clampf(durability, 0.0, max_dur)
	var seats: Array = []
	seats.resize(int(sp.get("seats", 1)))
	seats.fill("")
	var id := "vehicle_%d" % _next_id
	_next_id += 1
	var local: Vector3 = rec["local"]
	_vehicles[id] = {
		"id": id, "kind": kind, "owner": owner,
		"pos": WorldPos.normalized({ "chunk": rec["chunk"], "local": Vector3(local.x, _level(x, z), local.z) }),
		"heading": heading, "durability": dur, "seats": seats,
	}
	_sync_mesh(id)
	GameBus.vehicle_changed.emit(id, entry(id))
	return id

## The host's "place" intent: the item comes from the player's inventory, the vehicle goes `offset` metres from
## them. Returns "" on success, else a key from `REASONS` or `SILENT`.
func place_from(pid: String, item_id: String, offset: Vector3, heading: float) -> String:
	var kind := VehicleRules.kind_for_item(item_id)
	if kind == "" or not is_finite(offset.x) or not is_finite(offset.z) or not is_finite(heading):
		return "bad_args"
	var flat := Vector3(offset.x, 0.0, offset.z)
	if flat.length() > VehicleRules.board_reach():
		return "out_of_reach"
	if _is_downed(pid):
		return "downed"
	var inv: Variant = _inventory(pid)
	if inv == null or int(inv.get_item_count(item_id)) < 1:
		return "no_item"
	if _vehicles.size() >= MAX_VEHICLES or _owned_count(pid) >= MAX_PER_PLAYER:
		return "cap"
	var mrec := rider_record(_player_pos(pid))
	if mrec.is_empty():
		return "bad_args"
	var at_rec := WorldPos.normalized({ "chunk": mrec["chunk"], "local": (mrec["local"] as Vector3) + flat })
	var refused := refusal_at(kind, abs_x(at_rec), abs_z(at_rec))
	if refused != "":
		return refused
	var taken: Dictionary = inv.consume_items_with_durability({ item_id: 1 })
	if not bool(taken.get("success", false)):
		return "no_item"
	var removed: Dictionary = taken.get("removed", {})
	var durs: Array = removed.get(item_id, [])
	var dur := float(durs[0]) if not durs.is_empty() else -1.0
	place_record(pid, kind, at_rec, heading, dur)
	return ""

# ---------------------------------------------------------------------------
# Boarding
# ---------------------------------------------------------------------------

func vehicle_of(pid: String) -> String:
	return str(_aboard.get(pid, ""))

func is_aboard(pid: String) -> bool:
	return _aboard.has(pid)

## The seat index `pid` holds, -1 when they are not aboard.
func seat_of(pid: String) -> int:
	var vid := vehicle_of(pid)
	if vid == "":
		return -1
	return (_vehicles[vid]["seats"] as Array).find(pid)

## Board the vehicle `vid`. Returns "" on success, else a key from `REASONS` or `SILENT`.
func board(pid: String, vid: String) -> String:
	if not _vehicles.has(vid):
		return "bad_args"
	if _aboard.has(pid):
		return "already_aboard"   # not "occupied", whose message says someone else is aboard
	if _is_downed(pid):
		return "downed"
	var v: Dictionary = _vehicles[vid]
	var me: Variant = _player_pos(pid)
	if rider_record(me).is_empty() or not _in_reach(me, v["pos"]):
		return "out_of_reach"
	var owner := str(v.get("owner", ""))
	if pid != owner and not _same_clan(pid, owner):
		return "not_owner"
	var seats: Array = v["seats"]
	var seat := seats.find("")
	if seat < 0:
		return "full"
	if before_board.is_valid():
		before_board.call(pid)
	seats[seat] = pid
	_aboard[pid] = vid
	GameBus.vehicle_changed.emit(vid, entry(vid))
	return ""

## Take `pid` off their seat. Whoever held the wheel passes it to the first passenger left.
func disembark(pid: String) -> bool:
	if not _aboard.has(pid):
		return false
	var vid: String = _aboard[pid]
	var seats: Array = _vehicles[vid]["seats"]
	var idx := seats.find(pid)
	_aboard.erase(pid)
	if idx >= 0:
		seats[idx] = ""
	var promoted := ""
	if idx == 0:
		for i in range(1, seats.size()):
			if str(seats[i]) != "":
				seats[0] = seats[i]
				seats[i] = ""
				promoted = str(seats[0])
				break
	GameBus.vehicle_changed.emit(vid, entry(vid))
	if promoted != "":
		GameBus.vehicle_resolved.emit(promoted, "board", true, "")
	return true

## Disembark `pid` and tell them so.
func force_disembark(pid: String) -> void:
	if disembark(pid):
		GameBus.vehicle_resolved.emit(pid, "disembark", true, "")

## Take the empty vehicle `vid` into the owner's inventory with its durability. Returns "" or a key.
func pick_up(pid: String, vid: String) -> String:
	if not _vehicles.has(vid):
		return "bad_args"
	if _is_downed(pid):
		return "downed"
	var v: Dictionary = _vehicles[vid]
	if str(v.get("owner", "")) != pid:
		return "not_owner"
	if _occupied_count(v) > 0:
		return "occupied"
	var me: Variant = _player_pos(pid)
	if rider_record(me).is_empty() or not _in_reach(me, v["pos"]):
		return "out_of_reach"
	var inv: Variant = _inventory(pid)
	if inv == null:
		return "bad_args"
	var item := str(VehicleRules.spec(str(v["kind"])).get("item", ""))
	if item == "" or not inv.can_add_items({ item: 1 }):
		return "pack_full"
	# The item goes into the pack first: a refused add keeps the vehicle afloat instead of losing it.
	if not bool(inv.add_item(item, 1, [float(v["durability"])])):
		return "pack_full"
	_vehicles.erase(vid)
	_unmesh(vid)
	GameBus.vehicle_changed.emit(vid, {})
	return ""

# ---------------------------------------------------------------------------
# Driving (host)
# ---------------------------------------------------------------------------

## Move `vid` toward `target` (an exact record, or a Vector3 converted by `rider_record`) by at most its water speed
## times `dt` metres, never onto water shallower than its draft. The hull turns toward its travel at `TURN_RATE`.
## Returns whether it moved. Moving costs durability at `wearPerKm`. A move is not announced here: the wiring sends
## moved positions on its own throttle (`VehicleWiring._send_moves`).
func drive(vid: String, target: Variant, dt: float) -> bool:
	if not _vehicles.has(vid):
		return false
	var trec := rider_record(target)
	if trec.is_empty():
		return false
	var v: Dictionary = _vehicles[vid]
	var sp := VehicleRules.spec(str(v["kind"]))
	var rec: Dictionary = v["pos"]
	var hx := abs_x(rec)
	var hz := abs_z(rec)
	if float(v["durability"]) <= 0.0:
		return false   # worn out: it still floats and can be picked up, but no longer sails
	var off := WorldPos.offset_between(rec, trec)
	var to := Vector2(off.x, off.z)
	if to.length() < DRIVE_DEADBAND:
		return false
	var step := minf(to.length(), float(sp.get("waterSpeed", 0.0)) * dt)
	if step <= 0.0:
		return false
	var dir := to.normalized()
	var dx := dir.x * step
	var dz := dir.y * step
	var nx := hx + dx
	var nz := hz + dz
	if not (_depth(nx, nz) >= float(sp.get("draftMetres", 0.0))):
		return false
	# The step is added to the local offset and renormalised, so the record keeps its precision at any distance.
	var local: Vector3 = rec["local"]
	v["pos"] = WorldPos.normalized({ "chunk": rec["chunk"], "local": Vector3(local.x + dx, _level(nx, nz), local.z + dz) })
	var want := atan2(-dir.x, -dir.y)
	var cur := float(v["heading"])
	var turn := clampf(angle_difference(cur, want), -TURN_RATE * dt, TURN_RATE * dt)
	v["heading"] = wrapf(cur + turn, -PI, PI)
	v["durability"] = maxf(0.0, float(v["durability"]) - float(sp.get("wearPerKm", 0.0)) * step / 1000.0)
	_sync_mesh(vid)
	return true

## Host: every vehicle with a driver steps toward the driver's reported position.
func step(dt: float) -> void:
	if not is_host:
		return
	for vid: String in _vehicles.keys():
		var seats: Array = _vehicles[vid]["seats"]
		var driver := str(seats[0]) if not seats.is_empty() else ""
		if driver == "":
			continue
		var me: Variant = _player_pos(driver)
		var from: Dictionary = _vehicles[vid]["pos"]
		if not rider_record(me).is_empty() and drive(vid, me, dt):
			var off := WorldPos.offset_between(from, _vehicles[vid]["pos"])
			GameBus.vehicle_driven.emit(driver, Vector2(off.x, off.z).length())   # Phase 342

## Host: take off every passenger whose position is gone or further than the board reach from their seat.
func validate_riders() -> void:
	if not is_host:
		return
	for pid: String in _aboard.keys():
		var me: Variant = _player_pos(pid)
		var seat: Dictionary = seat_record(pid)
		if _is_downed(pid) or rider_record(me).is_empty() or seat.is_empty() or not _in_reach(me, seat):
			force_disembark(pid)

## Where `pid`'s seat is, as a position record: seat 0 at the vehicle, each later seat a metre further back along the
## hull. {} when they are not aboard.
func seat_record(pid: String) -> Dictionary:
	var vid := vehicle_of(pid)
	if vid == "":
		return {}
	var idx := seat_of(pid)
	if idx < 0:
		return {}
	var v: Dictionary = _vehicles[vid]
	var rec: Dictionary = v["pos"]
	var local: Vector3 = (rec["local"] as Vector3) + seat_offset(float(v["heading"]), idx)
	return WorldPos.normalized({ "chunk": rec["chunk"], "local": local })

## Whether `pid` is aboard and the water is under them (the host's read of their position). A rider aboard on land walks:
## the boat's speed does not apply and the road and walking caps do (Phase 234).
func is_afloat(pid: String) -> bool:
	if not _aboard.has(pid):
		return false
	var rec := rider_record(_player_pos(pid))
	return not rec.is_empty() and _depth(abs_x(rec), abs_z(rec)) > 0.0

## The speed (metres per second) the host accepts from a player aboard: the vehicle's water speed plus the turn the
## seat's distance aft allows (a seat swings wider on a turning hull), 0 when not aboard (on foot).
func accepted_speed(pid: String) -> float:
	var vid := vehicle_of(pid)
	if vid == "":
		return 0.0
	var water := float(VehicleRules.spec(str(_vehicles[vid]["kind"])).get("waterSpeed", 0.0))
	return water + TURN_RATE * SEAT_SPACING_M * float(maxi(0, seat_of(pid)))

func _on_player_left(pid: String) -> void:
	if not is_host:
		return
	disembark(pid)
	_last_intent.erase(pid)

# ---------------------------------------------------------------------------
# Intents (host)
# ---------------------------------------------------------------------------

func _on_intent(action: String, args: Dictionary, player_id: String) -> void:
	if not is_host:
		return
	if player_id == "" and local_player_id.is_valid():
		player_id = str(local_player_id.call())
	if player_id == "":
		return
	var reason := ""
	if not _gate(player_id):
		reason = "rate"
	else:
		match action:
			"place":
				var offset := Vector3(_num(args.get("ox")), 0.0, _num(args.get("oz")))
				reason = place_from(player_id, str(args.get("item", "")), offset, _num(args.get("heading")))
			"board":
				reason = board(player_id, str(args.get("id", "")))
			"disembark":
				reason = "" if disembark(player_id) else "not_aboard"
			"pick_up":
				reason = pick_up(player_id, str(args.get("id", "")))
			_:
				reason = "bad_args"
	GameBus.vehicle_resolved.emit(player_id, action, reason == "", reason)

static func _num(v: Variant) -> float:
	return float(v) if (v is int or v is float) and is_finite(float(v)) else NAN

# ---------------------------------------------------------------------------
# Wire and save
# ---------------------------------------------------------------------------

## Wire form of one vehicle ({} when unknown). `redact` maps a player id (a seat, the owner) for another machine; with
## no `redact` the owner is left off the entry.
func entry(vid: String, redact: Callable = Callable()) -> Dictionary:
	if not _vehicles.has(vid):
		return {}
	var v: Dictionary = _vehicles[vid]
	var seats: Array = []
	for s: Variant in v["seats"]:
		var pid := str(s)
		seats.append(redact.call(pid) if redact.is_valid() and pid != "" else pid)
	var out := {
		"id": vid, "kind": str(v["kind"]),
		"pos": WorldPos.pos_to_wire(v["pos"]), "heading": float(v["heading"]),
		"durability": float(v["durability"]), "seats": seats,
	}
	# The owner's handle goes out only redacted like a seat; with no redaction the owner stays off the wire.
	var owner := str(v["owner"])
	if redact.is_valid() and owner != "":
		out["owner"] = str(redact.call(owner))
	return out

## Client: apply a vehicle the host sent (an `entry`). Returns false when it is not a vehicle.
func apply_entry(e: Dictionary) -> bool:
	var vid := str(e.get("id", ""))
	var kind := str(e.get("kind", ""))
	var sp := VehicleRules.spec(kind)
	if vid == "" or sp.is_empty():
		return false
	var pos := record_of(e.get("pos"))
	var heading := float(e.get("heading", 0.0))
	if pos.is_empty() or not is_finite(heading):
		return false
	var seats: Array = []
	seats.resize(int(sp.get("seats", 1)))
	seats.fill("")
	var given: Variant = e.get("seats", [])
	for i in range(mini(seats.size(), (given as Array).size() if given is Array else 0)):
		seats[i] = str(given[i])
	# A move re-sends the vehicle: forget the old record without freeing its mesh, so the node is kept.
	for pid: String in _aboard.keys():
		if _aboard[pid] == vid:
			_aboard.erase(pid)
	_vehicles.erase(vid)
	var dur := clampf(float(e.get("durability", 0.0)), 0.0, float(sp.get("durability", 0.0)))
	_vehicles[vid] = {
		"id": vid, "kind": kind, "owner": str(e.get("owner", "")), "pos": pos,
		"heading": heading, "durability": dur, "seats": seats,
	}
	for s: Variant in seats:
		if str(s) != "":
			_aboard[str(s)] = vid
	_sync_mesh(vid)
	return true

## Forget a vehicle (client side of a "remove").
func drop(vid: String) -> void:
	if not _vehicles.has(vid):
		return
	for pid: String in _aboard.keys():
		if _aboard[pid] == vid:
			_aboard.erase(pid)
	_vehicles.erase(vid)
	_unmesh(vid)

## The vehicle's record (its `pos` is a WorldPos record; see `world_record`). {} when unknown.
func get_vehicle(vid: String) -> Dictionary:
	return _vehicles.get(vid, {})

func all_vehicles() -> Array:
	var out: Array = _vehicles.keys()
	out.sort()
	return out

## Save form: one Dictionary per vehicle, sorted by id.
## The id the next placed vehicle takes, saved with the world so an id is never reused after a reload.
func next_id() -> int:
	return _next_id

func restore_next_id(n: int) -> void:
	_next_id = maxi(_next_id, n)

func to_data() -> Array:
	var out: Array = []
	for vid: String in all_vehicles():
		var v: Dictionary = _vehicles[vid]
		out.append({
			"id": vid, "kind": v["kind"], "owner": v["owner"],
			"pos": WorldPos.pos_to_wire(v["pos"]), "heading": v["heading"], "durability": v["durability"],
		})
	return out

## Load the save form. Junk (unknown kinds, non-finite numbers, too many) is dropped; seats start empty.
func from_data(data: Variant) -> void:
	for vid: String in _vehicles.keys():
		_unmesh(vid)
	_vehicles.clear()
	_aboard.clear()
	if not (data is Array):
		return
	for e: Variant in data:
		if _vehicles.size() >= MAX_VEHICLES:
			break
		if not (e is Dictionary):
			continue
		var d: Dictionary = e
		var id := str(d.get("id", ""))
		var kind := str(d.get("kind", ""))
		var sp := VehicleRules.spec(kind)
		var pos := record_of(d.get("pos"))
		if sp.is_empty() or not id.begins_with("vehicle_") or id.length() > 32 or _vehicles.has(id):
			continue
		if pos.is_empty():
			continue
		var heading := float(d.get("heading", 0.0))
		var max_dur := float(sp.get("durability", 0.0))
		var dur := float(d.get("durability", max_dur))
		if not (is_finite(heading) and is_finite(dur)):
			continue
		var seats: Array = []
		seats.resize(int(sp.get("seats", 1)))
		seats.fill("")
		_vehicles[id] = {
			"id": id, "kind": kind, "owner": str(d.get("owner", "")), "pos": pos,
			"heading": heading, "durability": clampf(dur, 0.0, max_dur), "seats": seats,
		}
		var n := id.trim_prefix("vehicle_")
		if n.is_valid_int():
			_next_id = maxi(_next_id, n.to_int() + 1)
	for vid: String in _vehicles.keys():
		_sync_mesh(vid)

# ---------------------------------------------------------------------------
# Visuals (only when `render_visuals`)
# ---------------------------------------------------------------------------

func _sync_mesh(vid: String) -> void:
	if not render_visuals or not _vehicles.has(vid):
		return
	var v: Dictionary = _vehicles[vid]
	var mi: MeshInstance3D = _meshes.get(vid)
	if mi == null:
		mi = MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = MESH_SIZE.get(str(v["kind"]), Vector3(2.0, 0.3, 3.0))
		mi.mesh = box
		add_child(mi)
		_meshes[vid] = mi
	mi.position = WorldPos.to_scene(v["pos"], _origin_chunk) + _offset
	mi.rotation.y = float(v["heading"])

func _unmesh(vid: String) -> void:
	if _meshes.has(vid):
		(_meshes[vid] as Node).queue_free()
		_meshes.erase(vid)

## Move the scene under the vehicles by `shift` (the floating origin rebased).
func shift_scene(shift: Vector3) -> void:
	_offset += shift
	for vid: String in _meshes:
		(_meshes[vid] as Node3D).position += shift

## The floating origin moved to `origin`: every mesh is placed again from its record relative to the new origin chunk,
## so a hull far from the world origin is not rounded through an absolute float32 (`RebaseDriver` prefers this).
func shift_scene_to_origin(_shift: Vector3, origin: Vector2i) -> void:
	_origin_chunk = origin
	_offset = Vector3.ZERO
	for vid: String in _meshes:
		_sync_mesh(vid)
