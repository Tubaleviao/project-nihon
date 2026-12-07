extends "res://src/core/wiring.gd"
## Mount wiring (Phase 216) — gives the mount slice its facts from the creature population and the player
## registry, answers a rider with their result, tells other peers who rides what, and lifts the host's speed
## cap for a mounted player to the mount's factor times the walking speed.

const MountSlice := preload("res://src/creature/mount_slice.gd")
const AdminRules := preload("res://src/admin/admin_rules.gd")
const PlayerRegistry := preload("res://src/persistence/player_registry.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const CreaturePath := preload("res://src/creature/creature_path.gd")
const CreatureAI := preload("res://src/creature/creature_ai.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
## Slack over the exact mounted speed, as for a carried body (`CarcassWiring.CARRY_SPEED_SLACK`).
const SPEED_SLACK := 1.25

## The host's mount slice, built by `make_slice`.
var slice: Node = null

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	var m := MountSlice.new()
	slice = m
	m.is_host = not root._is_client
	m.creature_of = func(iid: String) -> String: return root._creature.get_instance_creature_id(iid)
	m.owner_of = func(iid: String) -> String: return root._creature.get_tamed_by(iid)
	m.alive = func(iid: String) -> bool: return not root._taming._instance_is_dead(iid)
	m.rider_downed = _rider_downed
	m.is_aboard_vehicle = func(pid: String) -> bool: return root._vehicle_wiring.is_aboard(pid)   # Phase 234
	m.in_water = _in_water
	m.position_of = func(iid: String) -> Variant: return root._creature.get_instance_position(iid)
	m.player_pos = _player_position
	m.local_body = root._player
	m.input_allowed = func() -> bool: return root._player != null and root._player.world_input_allowed()
	m.nearest_to = func(at: Variant, within: float) -> String: return str(root._creature.nearest_tamed_by(at, within, str(root._registry.local_player_id)))
	m.own_position = func() -> Variant: return root._player.get_world_pos()   # exact: metres are float32-coarse far out
	m.local_player_id = func() -> String: return str(root._registry.local_player_id)
	return m

## Whether `player_id` is down. The host's own rider is read off the live body: its registry HP is only folded in
## at a save, so a stale zero (a past death) would dismount the rider on every tick (PR #563 CI: 137 mount/dismount
## cycles, 0 m ridden). A remote rider's HP is the host-simulated registry value.
func _rider_downed(player_id: String) -> bool:
	if player_id == str(root._registry.local_player_id):
		return root._player != null and not root._player.is_alive()
	return PlayerRegistry.is_downed(root._registry.get_hp(player_id))

## Whether the creature stands in the sea or in a lake or river (Phase 217). A stream under
## `CreatureAI.FORD_WIDTH_M` is forded by creatures on their own (#573, #589), so it is not water here either.
func _in_water(iid: String) -> bool:
	var pos: Dictionary = root._creature.get_instance_pos(iid)
	if pos.is_empty():
		return false
	var tile: Vector2i = root._creature.tile_of_pos(pos)
	return stands_in_water(root._creature.fresh_water_width(tile), root._creature.surface_at_tile(tile))

## The pure rule behind `_in_water`: `width` is the fresh water's width at the tile (0 dry, INF a lake),
## `surface` the column top (NAN when unknown).
static func stands_in_water(width: float, surface: float) -> bool:
	if CreaturePath.blocks_water(width, CreatureAI.FORD_WIDTH_M):
		return true
	return not is_nan(surface) and surface < WorldShape.sea_level()

func _player_position(player_id: String) -> Variant:
	if player_id == str(root._registry.local_player_id):
		return root._player.get_position() if root._player != null else null
	var peer: int = root._registry.get_peer_id(player_id)
	if peer != 0 and root._networking.has_last_known_state(peer):
		return root._networking.get_last_known_state(peer)
	return null

func _connect_all() -> void:
	connect_bus(GameBus.mount_resolved, _on_resolved)
	connect_bus(GameBus.mount_changed, _on_changed)
	connect_bus(GameBus.mount_intent, _forward_mount)
	connect_bus(GameBus.dismount_intent, _forward_dismount)
	connect_bus(GameBus.player_joined, _on_player_joined)

## Client → host: ride one of my companions, or get off. No identity rides along; the host binds it.
func _forward_mount(instance_id: String, _player_id: String) -> void:
	if root._is_client:
		root._networking._broadcast({ "type": "mount_intent", "instance_id": instance_id })

func _forward_dismount(_player_id: String) -> void:
	if root._is_client:
		root._networking._broadcast({ "type": "dismount_intent" })

## Host: answer the rider who asked.
func _on_resolved(player_id: String, action: String, ok: bool, reason: String) -> void:
	if not root._is_client and player_id != "":
		GameBus.system_message.emit(("mount.ok." + action) if ok else ("mount.refused." + reason), [], player_id)
	if root._is_client or player_id == "" or player_id == str(root._registry.local_player_id):
		return
	var peer: int = root._registry.get_peer_id(player_id)
	if peer != 0:
		root._networking.send_own_state(peer, { "mount_result": { "action": action.left(16), "ok": ok, "reason": reason.left(32) } })

## Host: every peer learns who rides what (the rider's handle is the public one the wire already uses).
func _on_changed(player_id: String, instance_id: String) -> void:
	if root._is_client or root._networking == null:
		return
	root._networking._broadcast({ "type": "mount_changed", "player": root._networking.redact_for_client(player_id), "instance_id": instance_id })

## Host: a late joiner learns who already rides what (the broadcast only reaches peers connected at the time).
## Host: put `player_id` on foot and tell them (a rider boarding a boat, Phase 234).
func force_dismount(player_id: String) -> void:
	if slice != null:
		slice.force_dismount(player_id)

func _on_player_joined(peer_id: int, _player_id: String, _reconnected: bool) -> void:
	if root._is_client or slice == null or root._networking == null:
		return
	for pid: String in slice.riders():
		root._networking._deliver(peer_id, { "type": "mount_changed", "player": root._networking.redact_for_client(pid), "instance_id": slice.mounted_instance(pid) })

## The fastest horizontal speed (m/s) `peer` may move at while mounted; 0 when it is on foot (no mount cap).
func mounted_speed_cap(peer: int) -> float:
	if root._is_client or slice == null or root._networking == null:
		return 0.0
	var pid: String = root._networking.get_player_id(peer)
	if pid == "" or not slice.is_mounted(pid):
		return 0.0
	var rate: float = slice.accepted_speed(pid, PlayerSlice.SPEED * root._registry.stat_of(pid, "moveSpeedFactor")) * SPEED_SLACK
	rate *= root._road_wiring.mount_road_factor(peer)   # Phase 235: the road under the mount, from the host's own voxels
	# The admin moves the host set for the player (`/speed`, `/fly`) apply on a mount as on foot.
	if root._chat != null:
		var moves: Dictionary = root._chat.admin_moves_of(pid)
		rate *= float(moves["speed"]) * (AdminRules.FLY_SPEED_FACTOR if bool(moves["fly"]) else 1.0)
	return rate

## The host's speed cap for `peer`: the lower of the mount's and the carried body's (0 = that cap does not apply).
func peer_speed_cap(peer: int) -> float:
	return combine_caps(combine_caps(mounted_speed_cap(peer), root._carcass_wiring.peer_speed_cap(peer)), root._vehicle_wiring.peer_speed_cap(peer))   # Phase 234 — a boat's water speed

## Two speed caps where 0 means "none": the lower of the ones that apply, 0 when neither does.
static func combine_caps(a: float, b: float) -> float:
	if a <= 0.0:
		return maxf(b, 0.0)
	return a if b <= 0.0 else minf(a, b)

## The companion follows its rider's exact position (Phase 171 `{chunk, local}`) every frame.
func tick(_delta: float) -> void:
	if root._is_client or slice == null:
		return
	slice.validate_riders()
	for pid: String in slice.riders():
		var iid: String = slice.mounted_instance(pid)
		var exact: Dictionary = {}
		if pid == str(root._registry.local_player_id):
			exact = root._player.get_world_pos() if root._player != null else {}
		else:
			var peer: int = root._registry.get_peer_id(pid)
			exact = root._networking.get_last_known_exact(peer) if peer != 0 else {}
		if not exact.is_empty():
			# The creature stands the fabric's rider offset behind the rider (height comes from the ground).
			var off: Vector3 = slice.rider_offset(pid)
			if off != Vector3.ZERO:
				exact = WorldPos.normalized({ "chunk": exact["chunk"], "local": (exact["local"] as Vector3) - off })
			root._creature.set_instance_pos(iid, exact)
			# Carried out of its spawn chunk, the mount must not be despawned with it under the rider.
			root._creature.rehome_instance(iid)
