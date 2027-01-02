extends "res://src/core/wiring.gd"
## Phase 343 — bows: feeds `RangedSlice` what the host knows about a shooter, turns a hit into damage and Archery XP,
## tells the peers in range about arrows, and plays their sight, sound and the shooter's draw.

const WorkSkills := preload("res://src/character/work_skills.gd")
const RangedSlice := preload("res://src/battle/ranged_slice.gd")
const ArrowViews := preload("res://src/battle/arrow_views.gd")
const BowInput := preload("res://src/battle/bow_input.gd")
const CreatureBody := preload("res://src/creature/creature_body.gd")
const CameraClearance := preload("res://src/player/camera_clearance.gd")
const PlayerRegistry := preload("res://src/persistence/player_registry.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## How far the pointer's ray is followed to find what the player aims at.
const AIM_REACH_M := 60.0

## A flood of refused intents is answered once in this long.
const REFUSAL_GAP_MS := 500

var _told: Dictionary = {}   # player id -> msec of the last refusal told
var views: Node3D = null
var input: Node = null
## Arrows this machine was told about (drawn or not), for tests and the harness.
var seen := 0

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	var slice := RangedSlice.new()
	slice.shooter_fn = shooter_origin
	slice.pack_fn = func(pid: String) -> Object:
		return root._inventory if pid == root._registry.local_player_id else root._registry.get_inventory(pid)
	slice.held_fn = func(pid: String) -> String: return root._combat_wiring._registry_main_hand(pid)
	slice.bodies_fn = bodies_around
	slice.solid_fn = solid_at
	slice.hit_fn = land
	slice.tier_fn = func(pid: String) -> String:
		var tier: String = root._combat_wiring._skill_tier_of(pid, str(WorkSkills.combat().get("bow", "")))
		return tier if tier != "" else "novice"
	slice.wind_fn = wind_at
	slice.now_fn = func() -> float: return root._combat_wiring.status_now()
	return slice

func _connect_all() -> void:
	connect_bus(GameBus.bow_intent, _on_intent)
	connect_bus(GameBus.projectile_spawned, _on_spawned)
	connect_bus(GameBus.projectile_ended, _on_ended)
	connect_bus(GameBus.player_left, _on_player_left)

func unwire() -> void:
	for node: Node in [views, input]:
		if node != null and is_instance_valid(node):
			node.free()
	views = null
	input = null
	super.unwire()

func _on_player_left(pid: String) -> void:
	_told.erase(pid)
	if not root._is_client and root._ranged != null:
		root._ranged.forget(pid)

func _local(pid: String) -> bool:
	return pid == "" or pid == "player" or pid == root._registry.local_player_id

## A client forwards its own intent (no position: the host knows where it stands); the host resolves.
func _on_intent(action: String, direction: Vector3, player_id: String) -> void:
	if root._is_client:
		if player_id == "" and root._networking != null:
			root._networking._broadcast({ "type": "bow_intent", "a": action.left(8),
				"d": [direction.x, direction.y, direction.z] })
			if action == "draw":
				_play_draw(root._character.get_player_character())
		return
	if root._ranged == null:
		return
	var pid: String = root._registry.local_player_id if _local(player_id) else player_id
	if action != "cancel" and root._combat_wiring != null:
		root._combat_wiring.cancel_pending_swing(pid)
	var was_shots := int(root._ranged.in_flight())
	var why: String = root._ranged.intent(pid, action, direction)
	if why != "":
		var m := { "key": "ranged.refused." + why, "args": [] }
		var now := Time.get_ticks_msec()
		if why != "too_soon" and now - int(_told.get(pid, -REFUSAL_GAP_MS)) >= REFUSAL_GAP_MS:
			if _told.size() >= RangedSlice.MAX_TRACKED:
				_told.clear()
			_told[pid] = now
			GameBus.system_message.emit(str(m["key"]), m["args"], pid)
		return
	if action == "draw":
		if _local(player_id):
			_play_draw(root._character.get_player_character())
		var origin := shooter_origin(pid)
		var peer: int = root._registry.get_peer_id(pid)
		var key := "p:%d" % (1 if _local(player_id) else peer)
		if not root._is_server and not _local(player_id):
			_play_draw(root._combat_wiring._character_for_key(key))
		if not origin.is_empty():
			_to_peers(origin, { "k": "draw", "data": { "by": key } }, peer)
	elif action == "fire" and int(root._ranged.in_flight()) > was_shots and not _local(player_id):
		_sync_pack(pid)

func _sync_pack(pid: String) -> void:
	var pack: Object = root._registry.get_inventory(pid)
	if pack != null:
		GameBus.inventory_synced.emit(pid, pack.get_contents(), pack.get_durability_data())

## The exact position of the feet of `pid`, or {} when it may not shoot now (down, held, carrying, gone).
func shooter_origin(pid: String) -> Dictionary:
	if pid == "" or root._registry == null:
		return {}
	var combat: RefCounted = root._combat_wiring
	if root._status != null and root._status.is_immobilized(pid, combat.status_now()):
		return {}
	if root._battle != null and root._battle.attack_blocked.is_valid() and bool(root._battle.attack_blocked.call(pid)):
		return {}
	if pid == root._registry.local_player_id:
		if root._player == null or not root._player.is_alive() or root._player.carrying or root._player.is_immobilized():
			return {}
		return root._player.get_world_pos()
	var peer: int = root._registry.get_peer_id(pid)
	if peer == 0 or not root._networking.has_last_known_state(peer) or PlayerRegistry.is_downed(root._registry.get_hp(pid)):
		return {}
	return root._peer_wiring.peer_exact_pos(peer)

## Living wild creatures within `reach` of `origin`, their feet as offsets from it.
func bodies_around(origin: Dictionary, reach: float) -> Array:
	var out: Array = []
	if root._creature == null:
		return out
	var here := WorldPos.to_scene(origin, Vector2i.ZERO)
	for inst: Dictionary in root._creature.get_all_instances():
		var id := str(inst["instance_id"])
		if here.distance_to(inst["position"]) > reach + 8.0:
			continue
		var state: String = root._creature.get_instance_state(id)
		if state == "" or state == "dead" or root._creature.is_tamed(id):
			continue
		var radius := CreatureBody.radius_of(str(inst["creature_id"]))
		out.append({ "id": id, "feet": WorldPos.offset_between(origin, root._creature.get_instance_pos(id)),
			"radius": radius, "height": maxf(radius * 2.5, 1.0) })
	return out

func solid_at(origin: Dictionary, offset: Vector3) -> bool:
	if root._voxel == null:
		return false
	var v: Object = root._voxel
	return CameraClearance.point_solid(func(xz: Vector2) -> Array: return v.get_column_runs_at(xz),
		WorldPos.to_scene(origin, Vector2i.ZERO) + offset)

func wind_at(origin: Dictionary) -> float:
	if root._weather == null:
		return 0.0
	var state: String = root._weather.current_for(WorldPos.to_scene(origin, Vector2i.ZERO))
	return float((RangedSlice.rules().get("windByWeather", {}) as Dictionary).get(state, 0.0))

## Host: an arrow of `pid`'s met creature `instance_id`.
func land(pid: String, instance_id: String, damage: float, outcome: String) -> void:
	if root._battle == null or root._creature == null or root._creature.get_instance_state(instance_id) in ["", "dead"]:
		return
	var at: Vector3 = root._creature.get_instance_position(instance_id)
	var base_hp: float = root._battle.base_hp_of(instance_id)
	var attacker: String = "player" if pid == root._registry.local_player_id else pid
	var result: Dictionary = root._battle.apply_shot(attacker, instance_id, damage, outcome)   # it applies the target's status effects
	var inside: bool = root._terrain != null and NewcomerGrounds.inside(root._terrain.get_world_seed(), at.x, at.z)
	root._combat_wiring.combat_xp.on_arrow_hit(root._registry, pid, instance_id, str(result["outcome"]),
		RangedSlice.rules().get("xp", {}), base_hp, inside)

# --- what everyone sees ----------------------------------------------------------------------------------

func _on_spawned(data: Dictionary) -> void:
	var peer: int = root._registry.get_peer_id(str(data["by"]))
	var wire := data.duplicate()
	wire["by"] = "p:%d" % (1 if str(data["by"]) == root._registry.local_player_id else peer)
	_to_peers(data["origin"], { "k": "spawn", "data": to_wire(wire) })
	if not root._is_server:
		show_spawn(wire)

func _on_ended(data: Dictionary) -> void:
	_to_peers(data["origin"], { "k": "end", "data": to_wire(data) })
	if not root._is_server:
		show_end(data)

func _to_peers(origin: Dictionary, message: Dictionary, except: int = 0) -> void:
	var net: Node = root._networking
	if net == null or not net.is_host():
		return
	var here := WorldPos.to_scene(origin, Vector2i.ZERO)
	for peer: int in root.multiplayer.get_peers():
		if peer != except and net.in_aoi(peer, here):
			net.send_own_state(peer, { "projectile": message })

## A packet is JSON when it has no binary layout, so vectors and the exact origin travel as plain arrays.
static func to_wire(data: Dictionary) -> Dictionary:
	var out := data.duplicate()
	if out.get("origin") is Dictionary:
		out["origin"] = WorldPos.pos_to_wire(out["origin"])
	for key: String in ["velocity", "at"]:
		if out.get(key) is Vector3:
			var v: Vector3 = out[key]
			out[key] = [v.x, v.y, v.z]
	return out

## The announcement back from its wire form; what does not parse is left out.
static func from_wire(data: Dictionary) -> Dictionary:
	var out := data.duplicate()
	var origin := WorldPos.pos_from_wire(out.get("origin"))
	out.erase("origin")
	if not origin.is_empty():
		out["origin"] = origin
	for key: String in ["velocity", "at"]:
		var raw: Variant = out.get(key)
		out.erase(key)
		if raw is Array:
			var v := WorldPos.from_wire(raw, Vector3.INF)
			if v.is_finite():
				out[key] = v
	return out

## Client: the host's word on an arrow (`peer_wiring` hands every own-state packet to each module).
func apply_own_view(data: Dictionary) -> void:
	var message: Variant = data.get("projectile")
	if not root._is_client or not (message is Dictionary) or not (message.get("data") is Dictionary):
		return
	var kind := str(message.get("k", ""))
	var body := from_wire(message["data"])
	if kind == "spawn":
		show_spawn(body)
	elif kind == "draw":
		_play_draw(root._combat_wiring._character_for_key(str(body.get("by", ""))))
	else:
		show_end(body)

func show_spawn(data: Dictionary) -> void:
	seen += 1
	var by := str(data.get("by", ""))
	var combat: RefCounted = root._combat_wiring
	var iid: String = root._character.get_player_character() if _is_own(by) else combat._character_for_key(by)
	if root._is_client and by != "":
		combat._note_swung(by, Time.get_ticks_msec())   # the hit that follows is no swing
	if iid != "":
		root._character.trigger_attack(iid, "bow_release", -1.0, false)
	if root._is_server:
		return
	_ensure_views()
	views.spawn(data)
	_sound("combat.bow_fire", data.get("origin"), Vector3.ZERO)

func _is_own(key: String) -> bool:
	return root.multiplayer.has_multiplayer_peer() and key == "p:%d" % root.multiplayer.get_unique_id()

func show_end(data: Dictionary) -> void:
	if views != null:
		views.end(int(data.get("id", 0)))
	if str(data.get("hit", "")) != "":
		_sound("combat.arrow_hit", data.get("origin"), data.get("at", Vector3.ZERO))

func _sound(event: String, origin: Variant, offset: Variant) -> void:
	if root._player == null or not (origin is Dictionary) or not WorldPos.is_plausible_pos(origin) or not (offset is Vector3):
		return
	root._audio_wiring.play_at(event, WorldPos.to_scene(origin, Vector2i.ZERO) + root._player._origin.value + offset)

func _play_draw(iid: String) -> void:
	if iid != "":
		root._character.trigger_attack(iid, "bow_draw", -1.0, false)

func _ensure_views() -> void:
	if views == null:
		views = ArrowViews.new()
		views.shift_fn = func() -> Vector3: return root._player._origin.value if root._player != null else Vector3.ZERO
		root.add_child(views)

# --- the local player's hands ----------------------------------------------------------------------------

func tick(_delta: float) -> void:
	if input == null and not root._is_server and root._player != null:
		input = BowInput.new()
		input.bow_in_hand = bow_in_hand
		input.aim_fn = aim_direction
		root.add_child(input)

func bow_in_hand() -> bool:
	var iid: String = root._character.get_player_character()
	return iid != "" and not RangedSlice.bow_row(root._combat_wiring._main_hand(iid)).is_empty()

## From the player's eye toward what the pointer is on, else toward a point `AIM_REACH_M` along the pointer's ray.
func aim_direction() -> Vector3:
	var camera := root.get_viewport().get_camera_3d()
	if camera == null or root._player == null:
		return Vector3.FORWARD
	var mouse := root.get_viewport().get_mouse_position()
	var from := camera.project_ray_origin(mouse)
	var to := from + camera.project_ray_normal(mouse) * AIM_REACH_M
	var query := PhysicsRayQueryParameters3D.create(from, to)
	var met := camera.get_world_3d().direct_space_state.intersect_ray(query)
	var target: Vector3 = met.get("position", to)
	var eye: Vector3 = root._player.get_scene_position() + Vector3.UP * RangedSlice.EYE_HEIGHT_M
	return (target - eye).normalized()
