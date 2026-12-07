extends "res://src/core/wiring.gd"
## Phase 235 — roads and the host's speed cap. A road speeds the walk (`PlayerSlice.walking_speed`) and the ride; the
## host never takes a client's word for it. Its cap on a peer's reported travel reads the road under that peer from the
## HOST's own voxel data (`RoadRules.road_factor_at`), so a client claiming road speed off road is pulled back (the
## ledger and the teleport are `NetPackets._clamp_to_speed_cap`'s).
##
## On foot the cap is `SPEED` x the stat's `moveSpeedFactor` (never under 1) x the host's road factor x `FOOT_SLACK` x the
## admin moves (`/speed`, `/fly`); mounted, the mount's own cap (`MountWiring.mounted_speed_cap`) multiplies in
## `mount_road_factor` instead. The road is read where the host last placed the peer, so the step onto a road is allowed
## by the ledger's one-second budget (and the slack), never by the road itself.

const AdminRules := preload("res://src/admin/admin_rules.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")

## Slack over the exact walking speed: report batching and the step-up's advance (as `MountWiring.SPEED_SLACK`).
const FOOT_SLACK := 1.25

## The road factor under `peer` as the host has it (1.0 off road, or for a peer with no known position).
func road_factor(peer: int, mounted: bool) -> float:
	if root == null or root._voxel == null or root._networking == null or not root._networking.has_last_known_state(peer):
		return 1.0
	var p: Vector3 = root._networking.get_last_known_state(peer)
	return RoadRules.road_factor_at(root._voxel, Vector2(p.x, p.z), mounted, p.y)

func mount_road_factor(peer: int) -> float:
	return road_factor(peer, true)

## The fastest horizontal speed (m/s) `peer` may move at on foot; 0 when it is mounted (the mount's cap applies) or the
## machine is not the host.
func foot_speed_cap(peer: int) -> float:
	if root == null or root._is_client or root._networking == null or root._registry == null:
		return 0.0
	var pid: String = root._networking.get_player_id(peer)
	if pid == "" or (root._mount_wiring.slice != null and root._mount_wiring.slice.is_mounted(pid)) or root._vehicle_wiring.is_afloat(pid):
		return 0.0
	var admin := { "speed": 1.0, "fly": false }
	if root._chat != null:
		admin = root._chat.admin_moves_of(pid)
	var at: Vector3 = root._networking.get_last_known_state(peer) if root._networking.has_last_known_state(peer) else Vector3.ZERO
	return foot_cap(root._voxel, at, float(root._registry.stat_of(pid, "moveSpeedFactor")), float(admin["speed"]), bool(admin["fly"]))

## The on-foot cap (pure): `SPEED` x `max(1, move_factor)` x the road under `at` on `slice` x the slack x the admin moves.
static func foot_cap(slice: Object, at: Vector3, move_factor: float, admin_speed: float = 1.0, fly: bool = false) -> float:
	var rate: float = PlayerSlice.SPEED * maxf(1.0, move_factor) * RoadRules.road_factor_at(slice, Vector2(at.x, at.z), false, at.y) * FOOT_SLACK
	return rate * admin_speed * (AdminRules.FLY_SPEED_FACTOR if fly else 1.0)

func _connect_all() -> void:
	if root != null and root._networking != null:
		root._networking._m2.peer_relocates = relocates

## Whether only the on-foot cap binds `peer` (`NetPackets.peer_relocates`): no mount or carried body caps it.
func relocates(peer: int) -> bool:
	return root != null and root._mount_wiring.peer_speed_cap(peer) <= 0.0

## The host's speed cap for `peer`: the lower of the on-foot, mounted and carried-body caps (0 = none applies).
func peer_speed_cap(peer: int) -> float:
	return _mount_wiring_combine(foot_speed_cap(peer), root._mount_wiring.peer_speed_cap(peer))

func _mount_wiring_combine(a: float, b: float) -> float:
	return root._mount_wiring.combine_caps(a, b)
