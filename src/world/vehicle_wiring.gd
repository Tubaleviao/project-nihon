extends "res://src/core/wiring.gd"
## Vehicle wiring (Phase 234) — gives the vehicle slice its facts (the water under a point, the rider's exact
## position, the clan, the pack), answers a rider with their result, keeps the other peers told where each boat
## is (the host sends entries; a client applies them), lets the host step the boats each tick, holds a passenger
## in their seat on their own machine, and lifts the host's speed cap for a rider to the boat's water speed.

const VehicleSlice := preload("res://src/world/vehicle_slice.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const VehicleInput := preload("res://src/player/vehicle_input.gd")
const PlayerRegistry := preload("res://src/persistence/player_registry.gd")
## Slack over the exact waterSpeed, as for a mount (`MountWiring.SPEED_SLACK`).
const SPEED_SLACK := 1.25
## The host sends a moving boat's position at most this often; a boat that has just stopped is sent at once.
const MOVE_SEND_SEC := 0.1

## The host's (or the client's copy) vehicle slice, built by `make_slice`.
var slice: Node = null
## This machine's own rider: the vehicle they are aboard ("" on foot), its kind, and their seat (-1 on foot).
var _local_vid := ""
var _local_kind := ""
var _local_seat := -1
## Host: the position last sent for each vehicle, and the position at the previous tick (to spot a stop).
var _sent: Dictionary = {}
var _last_tick: Dictionary = {}

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	var v := VehicleSlice.new()
	slice = v
	v.is_host = not root._is_client
	v.render_visuals = not root._is_server
	v.depth_at = _depth_at
	v.level_at = _level_at
	v.player_pos = _rider_position
	v.rider_downed = _rider_downed
	v.same_clan = func(a: String, b: String) -> bool: return root._clans != null and root._clans.same_clan(a, b)
	v.inventory_of = func(pid: String) -> Variant: return root._registry.get_inventory(pid) if root._registry != null else null
	v.local_player_id = func() -> String: return _local_id()
	v.before_board = func(pid: String) -> void: root._mount_wiring.force_dismount(pid)
	return v

## Whether `pid` is down. The local rider is read off the live body; a remote rider's HP is the host's registry value
## (the same rule as the mount wiring's `_rider_downed`).
func _rider_downed(pid: String) -> bool:
	if root._registry == null:
		return false
	if pid == _local_id():
		return root._player != null and not root._player.is_alive()
	return PlayerRegistry.is_downed(root._registry.get_hp(pid))

## The local input (the placement click) and E's candidates: a client or listen host with a player (not a dedicated
## server). The click node lives under the slice, so it goes with it.
func attach() -> void:
	if root._is_server or slice == null or root._player == null:
		return
	var click: Node = VehicleInput.new()
	click.name = "VehicleInput"
	click.body = root._player
	click.input_allowed = root._player.world_input_allowed
	click.selected_item = func() -> String: return root._ui.hotbar.selected_item() if root._ui != null and root._ui.hotbar != null else ""
	slice.add_child(click)
	root._player._interact.vehicles_near = _vehicles_near

## E's candidates in the scene frame of `here` (the local player's scene position): every vehicle, with its offset
## from this player taken exactly (`WorldPos.offset_between`), and whether this player is aboard it.
func _vehicles_near(here: Vector3) -> Array:
	var out: Array = []
	if slice == null or root._player == null:
		return out
	var me: Dictionary = root._player.get_world_pos()
	if me.is_empty():
		return out
	for vid: String in slice.all_vehicles():
		var off := WorldPos.offset_between(me, slice.world_record(vid))
		out.append({ "id": vid, "pos": here + off, "aboard": vid == _local_vid })
	return out

## The vehicle this machine's player is aboard ("" on foot).
func local_vehicle_id() -> String:
	return _local_vid

func _connect_all() -> void:
	connect_bus(GameBus.vehicle_resolved, _on_resolved)
	connect_bus(GameBus.vehicle_changed, _on_changed)
	connect_bus(GameBus.vehicle_intent, _forward_intent)
	connect_bus(GameBus.vehicle_synced, _on_synced)
	connect_bus(GameBus.player_joined, _on_player_joined)
	connect_bus(GameBus.player_teleport, _on_teleport)
	if root._is_client and root.is_inside_tree():
		connect_bus(root.multiplayer.server_disconnected, _on_host_lost)

## This machine's player was teleported (admin move, waystone): they leave the boat, or the passenger hold would pull
## them straight back to their seat. The host disembarks its own player at once; a client lets go of the seat, and
## the host's `validate_riders` disembarks them when their next report is out of reach.
func _on_teleport(_pos: Dictionary) -> void:
	if _local_vid == "":
		return
	if not root._is_client and slice != null:
		slice.force_disembark(_local_id())
	_set_local("", "", -1)

## Client: the host is gone. Its boats and this player's seat went with it.
func _on_host_lost() -> void:
	if slice != null:
		slice.from_data([])
	_set_local("", "", -1)

func _local_id() -> String:
	return str(root._registry.local_player_id) if root._registry != null else ""

## The water depth (metres) over the world point (x, z): the fabric's lake level less the ground as it stands
## now (a dug pit lowers it). The column's top is the last solid run, the natural height when it has none.
func _depth_at(x: float, z: float) -> float:
	if root._terrain == null:
		return 0.0
	var xz := Vector2(x, z)
	var natural := float(root._terrain.get_height_at(xz))
	var level := float(TerrainSlice.Hydrology.level_for(root._terrain, x, z))
	var top := natural
	if root._voxel != null:
		var runs: Array = root._voxel.get_column_runs_at(xz)
		if not runs.is_empty():
			top = float(runs[-1]["top"])
	return VehicleRules.water_depth(level, natural, top)

func _level_at(x: float, z: float) -> float:
	return float(TerrainSlice.Hydrology.level_for(root._terrain, x, z)) if root._terrain != null else 0.0

## A rider's exact position in world metres (the slice's frame), or null when unknown. The local body reads its
## own exact position; a remote rider reads the last exact report the host has from their peer.
func _rider_position(pid: String) -> Variant:
	var exact: Dictionary = {}
	if pid == _local_id():
		exact = root._player.get_world_pos() if root._player != null else {}
	else:
		var peer: int = root._registry.get_peer_id(pid) if root._registry != null else 0
		exact = root._networking.get_last_known_exact(peer) if peer != 0 and root._networking != null else {}
	if exact.is_empty():
		return null
	return exact

# ---------------------------------------------------------------------------
# Intents and answers
# ---------------------------------------------------------------------------

## Client → host: place, board, leave or pick up. No identity rides along; the host binds it.
func _forward_intent(action: String, args: Dictionary, player_id: String) -> void:
	if root._is_client and player_id == "" and root._networking != null:
		root._networking._broadcast({ "type": "vehicle_intent", "action": action, "args": args })

## Host: answer the rider who asked, and keep this machine's own rider state in step with the host's slice.
func _on_resolved(player_id: String, action: String, ok: bool, reason: String) -> void:
	if player_id == "" or slice == null:
		return
	var key := ""
	if not ok:
		key = VehicleRules.refusal_key(reason)
		if reason == "no_item":
			key = "vehicle.refuse.no_item"
		elif reason == "pack_full":
			key = "placing.refused.full"
		elif reason == "cap":
			key = "vehicle.refuse.cap"
	if not root._is_client and key != "":
		GameBus.system_message.emit(key, [], player_id)
	if root._is_client:
		return
	var vid: String = slice.vehicle_of(player_id)
	if player_id == _local_id():
		_set_local(vid, _kind_of(vid), slice.seat_of(player_id))
		return
	var peer: int = root._registry.get_peer_id(player_id) if root._registry != null else 0
	if peer != 0 and root._networking != null:
		root._networking.send_own_state(peer, { "vehicle_result": {
			"action": action.left(16), "ok": ok, "reason": reason.left(32),
			"id": vid.left(32), "kind": _kind_of(vid), "seat": slice.seat_of(player_id),
		} })

## Client: this player's own answer (the host's `vehicle_result`), applied to the local body and the bus.
func apply_own_view(data: Dictionary) -> void:
	var res: Variant = data.get("vehicle_result", null)
	var local := _local_id()   # may be "" on a client that has not bound its id yet; the answer is its own anyway
	if not (res is Dictionary) or slice == null:
		return
	var r: Dictionary = res
	_set_local(str(r.get("id", "")).left(32), str(r.get("kind", "")).left(16), clampi(int(r.get("seat", -1)), -1, 8))
	GameBus.vehicle_resolved.emit(local, str(r.get("action", "")).left(16), bool(r.get("ok", false)), str(r.get("reason", "")).left(32))

func _kind_of(vid: String) -> String:
	return str(slice.get_vehicle(vid).get("kind", "")) if vid != "" and slice != null else ""

## The local rider's vehicle state: the body moves at the boat's water speed while afloat (on land it walks), and a passenger is
## held in their seat (`_hold_local_passenger`).
func _set_local(vid: String, kind: String, seat: int) -> void:
	# A passenger handed the helm steps forward to it, so the boat does not turn round and back up to their old seat.
	var promoted := vid != "" and vid == _local_vid and _local_seat > 0 and seat == 0
	_local_vid = vid
	_local_kind = kind if vid != "" else ""
	_local_seat = seat if vid != "" else -1
	if root._player != null:
		root._player.vehicle_speed = float(VehicleRules.spec(_local_kind).get("waterSpeed", 0.0)) if vid != "" else 0.0
		if promoted and slice != null and not slice.get_vehicle(vid).is_empty():
			root._player.place_at_world_pos(slice.get_vehicle(vid)["pos"])

# ---------------------------------------------------------------------------
# Entries: the host tells everyone, a client applies
# ---------------------------------------------------------------------------

## Host: a vehicle was placed, changed seats or was picked up (entry {}).
func _on_changed(vid: String, entry: Dictionary) -> void:
	if root._is_client or root._networking == null or slice == null:
		return
	if entry.is_empty():
		_sent.erase(vid)
		_last_tick.erase(vid)
		root._networking._broadcast({ "type": "vehicle_gone", "id": vid })
		return
	_sent[vid] = { "pos": slice.world_record(vid), "at": _now() }
	root._networking._broadcast({ "type": "vehicle_added", "vehicle": _wire(vid) })

## Client: the host's add, move or remove. A malformed entry is refused by the slice.
func _on_synced(action: String, entry: Dictionary) -> void:
	if slice == null or slice.is_host:
		return
	if action == "remove":
		slice.drop(str(entry.get("id", "")))
	else:
		slice.apply_entry(entry)

## Host: a late joiner learns every boat (the broadcast only reaches peers connected at the time).
func _on_player_joined(peer_id: int, _player_id: String, _reconnected: bool) -> void:
	if root._is_client or slice == null or root._networking == null:
		return
	for vid: String in slice.all_vehicles():
		root._networking._deliver(peer_id, { "type": "vehicle_added", "vehicle": _wire(vid) })

## A vehicle's entry with every seated player's handle redacted for the other peers.
func _wire(vid: String) -> Dictionary:
	return slice.entry(vid, root._networking.redact_for_client)

## Host: a moving boat's position goes out at most every `MOVE_SEND_SEC`, and once more when it stops. Positions are
## WorldPos records, compared exactly.
func _send_moves() -> void:
	var now := _now()
	for vid: String in slice.all_vehicles():
		var pos: Dictionary = slice.world_record(vid)
		var prev: Variant = _last_tick.get(vid)
		var still: bool = prev != null and _same_pos(prev, pos)
		_last_tick[vid] = pos
		if not _sent.has(vid):
			_sent[vid] = { "pos": pos, "at": now }
			continue
		var last: Dictionary = _sent[vid]
		if _same_pos(pos, last["pos"]):
			continue
		if still or now - float(last["at"]) >= MOVE_SEND_SEC:
			_sent[vid] = { "pos": pos, "at": now }
			root._networking._broadcast({ "type": "vehicle_moved", "vehicle": _wire(vid) })

static func _same_pos(a: Dictionary, b: Dictionary) -> bool:
	return a.get("chunk") == b.get("chunk") and a.get("local") == b.get("local")

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

# ---------------------------------------------------------------------------
# Per frame
# ---------------------------------------------------------------------------

func tick(delta: float) -> void:
	if slice == null:
		return
	if not root._is_client:
		slice.validate_riders()
		slice.step(delta)
		if root._networking != null:
			_send_moves()
	_hold_local_passenger()

## A passenger (not at the helm) stands at their seat on this machine each frame, so the boat carries them.
func _hold_local_passenger() -> void:
	if _local_vid == "" or _local_seat <= 0 or root._player == null:
		return
	var v: Dictionary = slice.get_vehicle(_local_vid)
	if v.is_empty():
		_set_local("", "", -1)
		return
	var rec: Dictionary = v["pos"]
	var local: Vector3 = (rec["local"] as Vector3) + VehicleSlice.seat_offset(float(v["heading"]), _local_seat)
	root._player.place_at_world_pos(WorldPos.normalized({ "chunk": rec["chunk"], "local": local }))

# ---------------------------------------------------------------------------
# Speed, save and load
# ---------------------------------------------------------------------------

## Whether `pid` is aboard a vehicle (a rider is not on foot; a mount cannot be ridden from a boat).
func is_aboard(pid: String) -> bool:
	return slice != null and slice.is_aboard(pid)

## Whether `pid` is aboard and the water is under them (the host's own read of their position). A rider aboard on land
## walks: the boat's speed does not apply, and the road and walking caps do (Phase 234).
func is_afloat(pid: String) -> bool:
	return slice != null and slice.is_afloat(pid)

## The host's speed cap (m/s) for a rider afloat: the boat's water speed with slack; 0 otherwise (no cap).
func peer_speed_cap(peer: int) -> float:
	if root._is_client or slice == null or root._networking == null:
		return 0.0
	var pid: String = root._networking.get_player_id(peer)
	if pid == "" or not is_afloat(pid):
		return 0.0
	return slice.accepted_speed(pid) * SPEED_SLACK

func to_data() -> Array:
	return slice.to_data() if slice != null else []

func next_id() -> int:
	return slice.next_id() if slice != null else 1

func load_record(world: Dictionary) -> void:
	if slice != null:
		slice.from_data(world.get("vehicles", []))
		slice.restore_next_id(int(world.get("vehicle_next_id", 0)))
