extends "res://src/core/wiring.gd"
## Combat wiring (Phase 132) — Combat, creature events and status effects.
## Moved out of game_root.gd; `root` is the GameRoot that owns the slices.

const DeathPush := preload("res://src/battle/death_push.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const TerrainSlice     := preload("res://src/terrain/terrain_slice.gd")
const BattleSlice      := preload("res://src/battle/battle_slice.gd")
const CreatureAI       := preload("res://src/creature/creature_ai.gd")
const PlayerRegistry   := preload("res://src/persistence/player_registry.gd")
const PlayerSlice      := preload("res://src/player/player_slice.gd")
const StatusEffects    := preload("res://src/battle/status_effects.gd")
const RigTree          := preload("res://src/character/rig_tree.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const PendingHit       := preload("res://src/battle/pending_hit.gd")
const HitFeel          := preload("res://src/battle/hit_feel.gd")
const ComboChain       := preload("res://src/battle/combo_chain.gd")
const GearTiers        := preload("res://src/character/gear_tiers.gd")
const I18n             := preload("res://src/core/i18n.gd")
const Diag             := preload("res://src/core/diag.gd")
const FightHud         := preload("res://src/battle/fight_hud.gd")
const NetPackets       := preload("res://src/networking/net_packets.gd")
const CameraClearance  := preload("res://src/player/camera_clearance.gd")
const CombatXp         := preload("res://src/battle/combat_xp.gd")
const NewcomerGrounds  := preload("res://src/world/newcomer_grounds.gd")

## Phase 340 — the host's combat skill XP (hits that paid, per player and creature).
var combat_xp := CombatXp.new()

func tick(delta: float) -> void:
	if root._battle != null:
		root._battle.tick_impacts()   # Phase 287: the hits whose impact time has come
		root._battle.prune_despawned()   # a despawned creature's HP goes with it
	_aim_clock += delta
	if _aim_clock >= AIM_POLL_SEC:
		_aim_clock = 0.0
		poll_aim()
	if not _pending_aim.is_empty():
		_flush_pending_aim()

## Phase 321 — the local player's aim: the creature a swing would hit, looked at a few times a second. A change is
## told to the host (a client's intent, at most once per poll) or read straight from the battle (the host's own body).
const AIM_POLL_SEC := 0.25
## A peer's `aim_target` intents are answered at most this often (trust boundary: a flood is dropped).
const AIM_MIN_INTERVAL_MS := 200
var _aim_clock: float = 0.0
var _aim_iid: String = ""
var _last_aim_ms: Dictionary = {}   # player id -> msec of the last answered intent
## Host: player id -> the latest aim intent that came inside the rate window, answered by `tick` once it has passed
## (one entry per connected peer; `forget_swinger` drops it).
var _pending_aim: Dictionary = {}

## Host: answers each held aim whose rate window has passed.
func _flush_pending_aim() -> void:
	var now := Time.get_ticks_msec()
	for pid in _pending_aim.keys():
		if now - int(_last_aim_ms.get(pid, 0)) >= AIM_MIN_INTERVAL_MS:
			var iid: String = _pending_aim[pid]
			_pending_aim.erase(pid)
			on_aim_target_intent(iid, pid)

## Host: eye height used by the line-of-sight test, above a body's feet.
const LOS_EYE_HEIGHT_M := 1.0
## Host: step of the walk along the eye-to-target segment (the voxel tile is 0.5 m).
const LOS_STEP_M := 0.5

## Pure: whether no solid voxel lies on the segment `from` -> `to` (logical positions). `runs_at` maps a Vector2 (x, z)
## to the column's runs, as `VoxelSlice.get_column_runs_at`. The endpoints are not tested (a body stands in its own tile).
static func line_clear(runs_at: Callable, from: Vector3, to: Vector3) -> bool:
	var len := from.distance_to(to)
	var steps := int(len / LOS_STEP_M)
	for i in range(1, steps + 1):
		var t := float(i) * LOS_STEP_M / len
		if t >= 1.0:
			break
		if CameraClearance.point_solid(runs_at, from.lerp(to, t)):
			return false
	return true

## Host: whether the peer's body (last known position) sees creature `instance_id` over the voxel field; true when
## there is no voxel slice to ask. Reads voxel data only, so it needs no physics frame.
func host_has_line_of_sight(peer: int, instance_id: String) -> bool:
	if root._voxel == null:
		return true
	var eye := Vector3(0.0, LOS_EYE_HEIGHT_M, 0.0)
	var from: Vector3 = root._networking.get_last_known_state(peer) + eye
	var to: Vector3 = root._creature.get_instance_position(instance_id) + eye
	var v: Object = root._voxel
	return line_clear(func(xz: Vector2) -> Array: return v.get_column_runs_at(xz), from, to)

func poll_aim() -> void:
	if root._player == null or root._creature == null or not root._player.has_method("get_world_pos") or not root._player._alive:
		return
	var iid: String = root._creature.nearest_creature(root._player.get_world_pos(), PlayerSlice.ATTACK_RANGE)
	set_local_aim(iid)

## The aim is on `iid` ("" = nothing); acts only on a change.
func set_local_aim(iid: String) -> void:
	if iid == _aim_iid:
		return
	_aim_iid = iid
	if iid == "":
		if fight_hud != null:
			fight_hud.on_aim("", -1.0)
		return
	if root._is_client:
		GameBus.aim_target_intent.emit(iid, "")
	elif root._battle != null:
		_ensure_hud()
		fight_hud.on_aim("c:" + iid, root._battle.aim_share(iid))

## Host: a peer aims at creature `instance_id` (`aim_target_intent` with the connection's player id). The peer alone
## gets the creature's HP share, and only for a live creature within reach of its body (the reach of a swing);
## an unknown, dead or distant target, or more than one intent per AIM_MIN_INTERVAL_MS, gets nothing. Returns
## whether a share was sent (for tests).
func on_aim_target_intent(instance_id: String, player_id: String) -> bool:
	if root._is_client or player_id == "" or player_id == "player" or player_id == root._registry.local_player_id:
		return false
	var peer := root._registry.get_peer_id(player_id)
	if peer <= 1 or not root._networking.has_last_known_state(peer) or root._creature == null or root._battle == null:
		return false
	var now := Time.get_ticks_msec()
	if _last_aim_ms.has(player_id) and now - int(_last_aim_ms[player_id]) < AIM_MIN_INTERVAL_MS:
		_pending_aim[player_id] = instance_id   # answered by tick once the window passes
		return false
	_pending_aim.erase(player_id)
	_last_aim_ms[player_id] = now
	var state := root._creature.get_instance_state(instance_id)
	if state == "" or state == "dead" or root._creature.is_tamed(instance_id):
		return false
	var gap: float = WorldPos.offset_between(root._peer_wiring.peer_exact_pos(peer), root._creature.get_instance_pos(instance_id)).length()
	if gap > PlayerSlice.ATTACK_RANGE + ATTACK_REACH_SLACK_M:
		return false
	if not host_has_line_of_sight(peer, instance_id):
		return false
	var share: float = root._battle.aim_share(instance_id)
	if share < 0.0:
		return false
	root._networking.send_aim_share(peer, "c:" + instance_id, share)
	return true

func _on_aim_share_synced(creature_key: String, share: float) -> void:
	if creature_key != "c:" + _aim_iid:
		return   # a late answer for a creature the aim has left
	_ensure_hud()
	fight_hud.on_aim(creature_key, share)

func _ensure_hud() -> void:
	if fight_hud != null and is_instance_valid(fight_hud):
		return
	fight_hud = FightHud.new()
	fight_hud.name = "FightHud"
	fight_hud.scene_position_fn = _creature_scene_pos
	fight_hud.name_fn = func(key: String) -> String: return I18n.content("creature", root._creature.get_instance_creature_id(key.substr(2)))
	root.add_child(fight_hud)
	fight_hud.readout.local_key = _local_wire_key()

## The local player's wire key as the host names it: "p:<peer id>" on a client, "p:1" on the host or offline.
func _local_wire_key() -> String:
	return "p:%d" % root.multiplayer.get_unique_id() if root._is_client else "p:1"

func _connect_all() -> void:
	if root._battle != null and not root._is_client:
		enable_impact_timing()
	if root._battle != null:
		root._battle.player_stat_fn = player_stat   # Phase 178 — a defending player's attribute stats
		root._battle.armour_fn = armour_of   # Phase 296 — a defending player's worn protection by damage type
	if root._creature != null:
		root._creature.player_points = local_body_points   # Phase 192 — creature models squash against the player
	connect_bus(GameBus.knockback_requested, _on_knockback_requested)
	connect_bus(GameBus.player_died, _on_status_player_died)
	connect_bus(GameBus.combat_hit_resolved, _on_combat_hit_resolved)
	connect_bus(GameBus.combat_swing_clip_synced, _on_swing_clip_synced)
	connect_bus(GameBus.combat_hit_synced, _on_combat_hit_synced)
	connect_bus(GameBus.combat_hit_detail_synced, _on_combat_hit_detail_synced)
	connect_bus(GameBus.player_damaged, _on_local_player_damaged)
	connect_bus(GameBus.player_hp_synced, _on_player_hp_synced)
	connect_bus(GameBus.block_mine_requested, _on_mine_swing)
	connect_bus(GameBus.player_damaged, on_player_damaged)
	connect_bus(GameBus.player_died, _on_player_died)
	connect_bus(GameBus.player_respawned, _on_player_respawned)
	connect_bus(GameBus.attack_intent, on_attack_intent)
	connect_bus(GameBus.aim_target_intent, on_aim_target_intent)
	connect_bus(GameBus.aim_share_synced, _on_aim_share_synced)
	connect_bus(GameBus.ability_intent, on_ability_intent)   # Phase 229
	connect_bus(GameBus.skill_slot_triggered, on_skill_slot_triggered)
	connect_bus(GameBus.creature_died, on_creature_died)
	connect_bus(GameBus.gesture_intent, _on_gesture_intent)
	connect_bus(GameBus.block_place_requested, _on_place_requested)   # #726
	connect_bus(GameBus.block_piece_requested, _on_piece_requested)   # Phase 402
	connect_bus(GameBus.creature_respawned, _on_creature_gone_pending)
	connect_bus(GameBus.creature_despawned, _on_creature_despawned_xp)
	if root._quit_after_boot:   # #747: the CI boot asserts the boot tail fires no combat round (#711)
		connect_bus(GameBus.combat_round_requested, _count_boot_combat_round)

## Player-side combat rounds requested before a `--quit-after-boot` boot quit; game_root logs it so CI can assert
## none (#711). A creature's own swing (its AI attacking a body that spawned beside it) is not the boot tail's doing
## and depends on where the random world put creatures, so it is not counted.
var boot_combat_rounds: int = 0
## Phase 312 — the client's bar and damage numbers, built on the first hit.
var fight_hud: Node3D = null

func _count_boot_combat_round(attacker_id: String, _defender_id: String) -> void:
	if is_creature_attacker(attacker_id, root._creature):
		return
	boot_combat_rounds += 1

## True when `attacker_id` names a creature instance (a `CreatureAI` round), not a player body.
static func is_creature_attacker(attacker_id: String, creature: Node) -> bool:
	return creature != null and creature.get_instance_state(attacker_id) != ""

## #726: also drop the hooks `_connect_all` set on the slices, so an unwired module leaves no callables behind.
func unwire() -> void:
	if fight_hud != null:
		if is_instance_valid(fight_hud):
			fight_hud.free()
		fight_hud = null
	if root != null and root._battle != null:
		root._battle.impact_queue = null
		root._battle.impact_info_fn = Callable()
		root._battle.impact_state_fn = Callable()
		root._battle.swing_started_fn = Callable()
		root._battle.player_stat_fn = Callable()
		root._battle.armour_fn = Callable()
	if root != null and root._creature != null:
		root._creature.player_points = Callable()
	super.unwire()

## Host: how far past `PlayerSlice.ATTACK_RANGE` a peer's swing may land, measured from the host's last record
## of that peer — covers the creature and the peer moving between the peer's aim and the packet.
const ATTACK_REACH_SLACK_M := 1.5
## Host: the shortest gap between two of one peer's swings. A swing has no cooldown of its own yet, so this only
## bounds a flooding client (the packet bucket alone allows 40 rounds a second).
const ATTACK_MIN_INTERVAL_MS := 200
## player id -> Time.get_ticks_msec() of that player's last accepted swing.
var _last_swing_ms: Dictionary = {}
## Host: player id -> Time.get_ticks_msec() of that peer's last ability intent, accepted or refused. A refusal
## answers with a system message, so intents closer than `ATTACK_MIN_INTERVAL_MS` are dropped unanswered.
var _last_ability_ms: Dictionary = {}
## Host: attacker id -> { weapon, step, at } for a peer drawn no body here (a dedicated host), so its combo advances.
var _bodyless_combo: Dictionary = {}
## Host: attacker id -> the combo clip `impact_info` just picked, read once by `_on_swing_started` (#726).
var _last_swing_clip: Dictionary = {}
## Client: wire key -> the clip of the swing the host announced next for it (#726), read once by `_swing`.
var _swing_clips: Dictionary = {}

## Host: a peer's swing (`attack_intent`, re-emitted by NetworkingSlice with the connection's player id). The
## host checks everything it can know itself: the peer is connected and not downed or held, the target is a
## living untamed creature, the host's record of the peer is within reach of it, and the swing rate. Then it
## requests the round with the peer's player id as the attacker; BattleSlice applies `attack_blocked` (a
## carried body) and resolves it, and `combat_hit_resolved` animates it for everyone. Returns whether the
## round was requested (for tests).
func on_attack_intent(instance_id: String, player_id: String) -> bool:
	if root._is_client or player_id == "" or player_id == "player" or player_id == root._registry.local_player_id:
		return false   # the local body's own swings come in as combat_round_requested("player", …)
	var peer := root._registry.get_peer_id(player_id)
	if peer == 0 or not root._networking.has_last_known_state(peer):
		return false
	if PlayerRegistry.is_downed(root._registry.get_hp(player_id)):
		return false
	if root._status != null and root._status.is_immobilized(player_id, status_now()):
		return false
	if root._creature == null:
		return false
	var state := root._creature.get_instance_state(instance_id)
	if state == "" or state == "dead" or root._creature.is_tamed(instance_id):
		return false
	var reach := PlayerSlice.ATTACK_RANGE + ATTACK_REACH_SLACK_M
	var gap: float = WorldPos.offset_between(root._peer_wiring.peer_exact_pos(peer), root._creature.get_instance_pos(instance_id)).length()
	if gap > reach:
		return false
	if root._battle != null and root._battle.impact_queue != null and root._battle.impact_queue.has_pending(player_id):
		return false   # a swing is already in flight: a dropped click must not restart the rate window
	var now := Time.get_ticks_msec()
	if _last_swing_ms.has(player_id) and now - int(_last_swing_ms[player_id]) < ATTACK_MIN_INTERVAL_MS:
		return false   # read-only: too soon; the cheap check goes before the line-of-sight walk
	if not host_has_line_of_sight(peer, instance_id):
		return false   # a wall between: refused before the rate window is spent
	_last_swing_ms[player_id] = now
	GameBus.combat_round_requested.emit(player_id, instance_id)
	return true

## Phase 229 — host: a combat ability (`ability_intent`; player_id "" or the local id is this machine's own
## player, anything else a peer bound by NetworkingSlice). The host decides from its own records: the user's
## skill tier for the ability's skill and the tier of the weapon it wields (`_registry_main_hand`: the held
## hotbar item, else the worn main hand; bare hands and another skill's weapon are novice). A refused ability
## requests no round, so no damage is dealt, and the user is told why in their own locale. An accepted one is a
## swing at the target through the same checks as a plain attack (a peer's through `on_attack_intent`).
## Returns the `ability_resolved` result (empty on a client, which forwards the intent instead).
func on_ability_intent(ability: String, instance_id: String, player_id: String) -> Dictionary:
	if root._is_client:
		return {}
	var local := player_id == "" or player_id == "player" or player_id == root._registry.local_player_id
	var pid: String = root._registry.local_player_id if local else player_id
	var spec := GearTiers.ability_spec(ability)
	var reason := "unknown_ability"
	if not local:
		var now := Time.get_ticks_msec()
		var flooding := _last_ability_ms.has(pid) and now - int(_last_ability_ms[pid]) < ATTACK_MIN_INTERVAL_MS
		_last_ability_ms[pid] = now
		if flooding:
			var dropped := { "ability": ability, "instance_id": instance_id, "success": false, "reason": "rate_limited",
				"player_id": pid }
			GameBus.ability_resolved.emit(dropped)
			return dropped
	if not spec.is_empty():
		reason = GearTiers.check_ability(ability, _skill_tier_of(pid, str(spec["skill"])), _wielded_weapon(pid, local))
	if reason == "":
		var ok := _local_ability_round(instance_id) if local else on_attack_intent(instance_id, pid)
		if not ok:
			reason = "rejected"
	var result := { "ability": ability, "instance_id": instance_id, "success": reason == "", "reason": reason,
		"player_id": pid }
	GameBus.ability_resolved.emit(result)
	if reason != "" and reason != "rejected" and pid != "":
		var m := I18n.reason_msg(reason)
		GameBus.system_message.emit(str(m["key"]), m["args"], pid)
	return result

## The weapon a player's ability is judged with, from the host's records: the held item, else the worn main hand
## (`_registry_main_hand`); a worn-out one counts as bare hands, as a worn-out tool does for crafting.
func _wielded_weapon(pid: String, local: bool) -> Array:
	var inv: Object = root._inventory if local else root._registry.get_inventory(pid)
	var out: Array = []
	# The held/main-hand weapon, and the worn off hand (a shield) — each only while it has wear left.
	for item: String in [_registry_main_hand(pid), str(root._registry.get_equipment(pid).get("OffHand", ""))]:
		out.append(item if GearTiers.has_wear_left(inv, item) else "")
	return out

## The tier a player holds in a skill, as crafting and the hotbar read it.
func _skill_tier_of(pid: String, skill: String) -> String:
	if root._crafting != null:
		return str(root._crafting.get_skill_for(pid, skill))
	var t: String = root._registry.get_skill_tier(pid, skill)
	return t if t != "" else "novice"

## Host: the local player's ability round at `instance_id`: alive, free to act, target a living untamed creature
## within reach. Returns whether the round was requested.
func _local_ability_round(instance_id: String) -> bool:
	if root._player == null or root._creature == null or not root._player.is_alive() or root._player.carrying:
		return false
	if root._player.is_immobilized():
		return false
	var state := root._creature.get_instance_state(instance_id)
	if state == "" or state == "dead" or root._creature.is_tamed(instance_id):
		return false
	var gap: float = WorldPos.offset_between(root._player.get_world_pos(), root._creature.get_instance_pos(instance_id)).length()
	if gap > PlayerSlice.ATTACK_RANGE:
		return false
	GameBus.combat_round_requested.emit("player", instance_id)
	return true

## Phase 229 — a hotbar skill box (this machine's player): a combat skill fires its highest ability the skill
## tier and the wielded weapon both reach (else the highest the skill reaches, else its first, so the host says
## which tier is missing) at the nearest creature in reach. The host decides; a client's intent is forwarded by
## NetworkingSlice.
func on_skill_slot_triggered(_slot: int, skill: String) -> void:
	if not GearTiers.is_combat_skill(skill) or root._player == null or root._creature == null:
		return
	var ability := GearTiers.best_usable(skill, _skill_tier_of("", skill), GearTiers.wielded_items(root._character, root._inventory))
	if ability == "":
		ability = str((GearTiers.abilities_of(skill)[0] as Dictionary)["ability"])
	var target: String = root._creature.nearest_creature(root._player.get_world_pos(), PlayerSlice.ATTACK_RANGE)
	if target != "":
		GameBus.ability_intent.emit(ability, target, "")

## Host: a creature a peer killed. The peer's client resolves no rounds of its own, so it never sees the
## `creature_died` its tutorial counts; the host tells only that peer, by species. Returns the peer told (0 none).
func on_creature_died(entity_id: String, _pos: Vector3, killer_id: String, _landing: Vector3) -> int:
	_cancel_pending_at(entity_id)
	if root._is_client or killer_id == "" or killer_id == "player" or killer_id == root._registry.local_player_id:
		return 0
	var peer := root._registry.get_peer_id(killer_id)
	if peer == 0:
		return 0
	var species: String = root._creature.get_instance_creature_id(entity_id) if root._creature != null else ""
	if species == "":
		species = entity_id if GameData.CREATURES.has(entity_id) else ""
	root._networking.send_creature_killed(peer, species)
	return peer

## Phase 287 — host: a pending hit aimed at a creature that died or respawned is dropped (a respawn reuses the id,
## so it would land on the new creature).
func _cancel_pending_at(target_id: String) -> void:
	if root._battle != null and root._battle.impact_queue != null:
		root._battle.impact_queue.cancel_target(target_id)

## Phase 340 — host: a creature gone from the world forgets the hits that paid on it (its id is reused on a reload).
func _on_creature_despawned_xp(instance_id: String) -> void:
	combat_xp.forget_target(instance_id)

func _on_creature_gone_pending(instance_id: String, _creature_id: String) -> void:
	combat_xp.forget_target(instance_id)
	_cancel_pending_at(instance_id)

## Phase 287 — host: another action (a gesture, mining) started after the click cancels the swing's pending hit.
func cancel_pending_swing(player_id: String) -> void:
	if root._is_client or root._battle == null or root._battle.impact_queue == null:
		return
	root._battle.impact_queue.cancel("player" if player_id == "" else player_id)
	if player_id == root._registry.local_player_id:
		root._battle.impact_queue.cancel("player")

func _on_gesture_intent(_gesture_id: String, player_id: String) -> void:
	cancel_pending_swing(player_id)

## #726 — placing a block is another action, like mining: it cancels the swing's pending hit. The request names the
## builder (`block_placed` does not), and the host sees it whether or not the placement then goes through.
func _on_place_requested(_position: Vector3, _normal: Vector3, player_id: String, _material: String, _exact: Dictionary) -> void:
	cancel_pending_swing(player_id)

func _on_piece_requested(_piece: String, _rotation: int, _position: Vector3, player_id: String, _exact: Dictionary) -> void:
	cancel_pending_swing(player_id)

## Drop a departed player's swing clock (called from the peer-left path).
func forget_swinger(player_id: String) -> void:
	_last_swing_ms.erase(player_id)
	_last_ability_ms.erase(player_id)
	_last_aim_ms.erase(player_id)
	_pending_aim.erase(player_id)
	_bodyless_combo.erase(player_id)
	_last_swing_clip.erase(player_id)
	_unplaced_swing_warned.erase(player_id)
	if root._battle != null and root._battle.impact_queue != null:
		root._battle.impact_queue.cancel(player_id)

## Phase 287 — host: turn on impact timing. A player's swing then plays its clip at the click and deals its damage at
## the clip's impact time, after `impact_state` re-checked it.
func enable_impact_timing() -> void:
	root._battle.impact_queue = PendingHit.new()
	root._battle.impact_info_fn = impact_info
	root._battle.impact_state_fn = impact_state
	root._battle.swing_started_fn = _on_swing_started

## Host: a player's swing was queued. Its own clip already plays here; clients in range see it at the click, not
## when (or if) the hit lands.
func _on_swing_started(attacker_id: String, defender_id: String) -> void:
	root._gesture_wiring.note_action(attacker_id)   # a swing ends a pose at the click, hit or no hit
	var clip := str(_last_swing_clip.get(attacker_id, ""))
	_last_swing_clip.erase(attacker_id)
	if root._networking == null or not root._networking.is_host():
		return
	var a_key := _wire_key(attacker_id)
	var at: Variant = _event_position(a_key, _wire_key(defender_id))
	if at == null:
		# #726: no body or report places the attacker or the target, so no viewer can be chosen by range; the outcome
		# path skips the same way. Said once per attacker so a silent gap shows in the log.
		if not _unplaced_swing_warned.has(attacker_id):
			_unplaced_swing_warned[attacker_id] = true
			Diag.warn("CombatWiring: swing of %s at %s not announced (no position for either)" % [a_key, _wire_key(defender_id)])
		return
	# #726: the clip the host's combo chain picked, so every viewer plays the same step.
	root._networking.send_combat_hit(a_key, _wire_key(defender_id), "swing", at, clip)

## Attackers whose unplaced swing was already logged (`_on_swing_started`).
var _unplaced_swing_warned: Dictionary = {}

func _attacker_character(attacker_id: String) -> String:
	return _character_for_key(_wire_key(attacker_id))

## The held hotbar item (Phase 280) else the main-hand item the host's registry holds for a player with no body
## here. #726: the local "player" reads its own registry id, so a bodyless local swing keeps its weapon class.
func _registry_main_hand(attacker_id: String) -> String:
	if attacker_id == "player":
		attacker_id = root._registry.local_player_id
	if attacker_id == "":
		return ""
	return root._held_item_wiring.hand_of(attacker_id)   # Phase 367: an empty box is bare hands

func _main_hand(iid: String) -> String:
	return root._character._held.hand_of(iid)

## The swing an attacker just started: plays its clip (advancing the combo) and reports weapon, step and the length
## of the clip that actually played. An attacker with no body here (a dedicated host draws none for a peer) takes
## its weapon from the registry's equipment and advances its own chain in `_bodyless_combo`.
func impact_info(attacker_id: String) -> Dictionary:
	var iid := _attacker_character(attacker_id)
	if iid == "":
		var item := _registry_main_hand(attacker_id)
		var weapon: String = ComboChain.weapon_class(item, GameData.ITEMS)
		var now := Time.get_ticks_msec() / 1000.0
		var last: Dictionary = _bodyless_combo.get(attacker_id, {})
		var bstep: int = ComboChain.next_step(weapon, str(last.get("weapon", "")), int(last.get("step", -1)), now - float(last.get("at", -1e9)))
		_bodyless_combo[attacker_id] = { "weapon": weapon, "step": bstep, "at": now }
		_last_swing_clip[attacker_id] = ComboChain.clip_for(weapon, bstep)
		return { "weapon": weapon, "item": item, "step": bstep, "clip_length": ComboChain.placeholder_length(weapon, bstep) }
	root._character.trigger_attack(iid)
	var inst: Dictionary = root._character._instances[iid]
	var combo: Dictionary = inst.get("combo", {})
	var lengths: Dictionary = inst.get("swing_lengths", {})
	var weapon := str(combo.get("weapon", "unarmed"))
	var step := int(combo.get("step", 0))
	var clip: String = ComboChain.clip_for(weapon, step, lengths if not lengths.is_empty() else null)
	if not lengths.has(clip):
		clip = RigTree.ATTACK_DEFAULT   # the clip `trigger_attack` played
	_last_swing_clip[attacker_id] = ComboChain.clip_for(weapon, step)   # the step's clip: each viewer's rig falls back on its own
	return { "weapon": weapon, "item": _main_hand(iid), "step": step, "clip_length": float(lengths.get(clip, 0.5)) }

## The state at impact for `PendingHit.refusal`, with the same checks as the click: both alive, the attacker not
## immobilised (a stagger or paralysis), not carrying a body, the target living and untamed, and the target within
## reach of the attacker's exact position now.
func impact_state(entry: Dictionary) -> Dictionary:
	var attacker: String = entry["attacker"]
	var target: String = entry["target"]
	var iid := _attacker_character(attacker)
	var state := root._creature.get_instance_state(target) if root._creature != null else ""
	var is_local := attacker == "player" or attacker == root._registry.local_player_id
	var gap := INF
	var apos: Variant = null
	if is_local:
		apos = root._player.get_world_pos() if root._player != null else null
	else:
		var peer: int = root._registry.get_peer_id(attacker)
		if peer != 0 and root._networking.has_last_known_state(peer):
			apos = root._peer_wiring.peer_exact_pos(peer)
	if apos is Dictionary and state != "":
		gap = WorldPos.offset_between(apos, root._creature.get_instance_pos(target)).length()
	var alive := true
	if is_local:
		alive = root._player != null and not PlayerRegistry.is_downed(root._player.get_hp())
	else:
		alive = not PlayerRegistry.is_downed(root._registry.get_hp(attacker))
	var stopped: bool = root._status != null and root._status.is_immobilized(attacker, status_now())
	var blocked: bool = root._battle.attack_blocked.is_valid() and root._battle.attack_blocked.call(attacker)
	return { "attacker_alive": alive, "attacker_staggered": stopped or blocked,
		"attacker_item": _main_hand(iid) if iid != "" else _registry_main_hand(attacker),
		"target_alive": state != "" and state != "dead" and not root._creature.is_tamed(target), "gap": gap,
		"reach": PlayerSlice.ATTACK_RANGE + ATTACK_REACH_SLACK_M }

## Phase 192 — the local player's feet in scene coordinates (none before the body exists).
func local_body_points() -> Array:
	return [root._player.get_scene_position()] if root._player != null else []

## Phase 156 — one swing resolved on the host (a miss too): animate the attacker and the target here and
## tell the clients in range. Ids become wire keys first, so both sides run the same animation path.
func _on_combat_hit_resolved(attacker_id: String, defender_id: String, outcome: String, damage: float) -> void:
	if root._is_client:
		return
	_grant_combat_xp(attacker_id, defender_id, outcome)
	var a_key := _wire_key(attacker_id)
	var d_key := _wire_key(defender_id)
	var reaction := reaction_for(defender_id, damage)
	_animate_hit(a_key, d_key, outcome, reaction)
	if outcome != "miss" and (attacker_id == "player" or attacker_id == root._registry.local_player_id):
		_hit_feel(d_key)
	if outcome != "miss" and outcome != "kill":
		push_struck(attacker_id, defender_id, reaction)
		if reaction == "stagger" and BattleSlice.is_player_target(defender_id):
			cancel_pending_swing(defender_id)   # a staggered player's swing in flight is lost
	var wire_dmg: float = NetPackets.wire_damage(damage) if outcome != "swing" else -1.0
	# Phase 312: only a creature's HP share is told, and not on a swing; a player's health never leaves the host.
	var share := -1.0
	if outcome != "swing" and root._battle != null and not BattleSlice.is_player_target(defender_id):
		share = root._battle.hp_share(defender_id)
	# A non-lethal heavy hit goes out as "stagger" so every client plays the stagger clip too (and draws it larger).
	var wire := "stagger" if reaction == "stagger" and (outcome == "hit" or outcome == "critical") else outcome
	# Only a hosting machine has clients to tell; offline, the send would just warn on every swing.
	if root._networking != null and root._networking.is_host():
		var at: Variant = _event_position(a_key, d_key)
		if at != null:   # no resolvable position: an AOI broadcast around the origin would be wrong
			# A creature's hit on a player is announced to the area with no numbers: its damage goes to the struck peer alone.
			var struck_player := d_key.begins_with("p:")
			root._networking.send_combat_hit(a_key, d_key, wire, at, "", -1.0 if struck_player or outcome == "swing" else wire_dmg, share)
			if struck_player and outcome != "swing":
				root._networking.send_combat_damage(int(d_key.substr(2)), a_key, d_key, wire, damage)
	# The hosting (or offline) player reads the fight too: clients get this on the packet, the host here, and the host
	# reads the same snapped figures a client does.
	_on_combat_hit_detail_synced(a_key, d_key, wire, wire_dmg, NetPackets.wire_share(share))

## Phase 340 — host: the skill XP a resolved hit earns. A player's landed hit on a creature grows the skill of what the
## player wields (`CombatXp`); a creature's hit on a player wearing a shield with wear left grows Shieldcraft. A hit on
## another player, a miss and a swing grant nothing; the host's own records decide, never a client message.
func _grant_combat_xp(attacker_id: String, defender_id: String, outcome: String) -> void:
	if outcome == "miss" or outcome == "swing" or root._registry == null:
		return
	if BattleSlice.is_player_target(defender_id):
		if not is_creature_attacker(attacker_id, root._creature):
			return   # a player's hit on a player grows nothing
		var dpid: String = root._registry.local_player_id if defender_id == "player" else defender_id
		var inv: Object = root._inventory if dpid == root._registry.local_player_id else root._registry.get_inventory(dpid)
		var shield := str(root._registry.get_equipment(dpid).get("OffHand", ""))
		var worn := inv != null and shield != "" and EquipmentRules.category_of(shield) == "shield" and GearTiers.has_wear_left(inv, shield)
		var cpos: Vector3 = root._creature.get_instance_position(attacker_id) if root._creature != null else Vector3.ZERO
		var cin := root._terrain != null and NewcomerGrounds.inside(root._terrain.get_world_seed(), cpos.x, cpos.z)
		combat_xp.on_hit_taken(root._registry, dpid, attacker_id, outcome, worn, cin)
		return
	if not BattleSlice.is_player_target(attacker_id) or root._battle == null or root._creature == null:
		return
	var pid: String = root._registry.local_player_id if attacker_id == "player" else attacker_id
	var local := pid == root._registry.local_player_id
	var weapon: String = _wielded_weapon(pid, local)[0]
	if root._creature.get_instance_state(defender_id) == "":
		return   # the creature is gone: no position to judge the ground by
	var at: Vector3 = root._creature.get_instance_position(defender_id)
	var inside := root._terrain != null and NewcomerGrounds.inside(root._terrain.get_world_seed(), at.x, at.z)
	combat_xp.on_hit(root._registry, pid, defender_id, outcome, weapon, root._battle.max_hp_of(defender_id), inside)

## Phase 287 — host: a creature a player's landed (non-killing) hit struck is pushed a short way away from the
## attacker, the fabric's `knockbackLight` or (for a stagger) `knockbackHeavy` metres, stopping at ground it can
## step onto. Returns the metres moved (0 when nothing moved). Only with impact timing on. A struck player (#726)
## is pushed the same way by `_push_player`.
func push_struck(attacker_id: String, defender_id: String, reaction: String) -> float:
	if root._battle == null or root._battle.impact_queue == null or root._voxel == null:
		return 0.0
	if attacker_id != "player" and not BattleSlice.is_player_target(attacker_id):
		return 0.0
	var res: Resource = GameData.WORLD_SYSTEMS.get("CombatCombos", null)
	if res == null:
		return 0.0
	var metres := float(res.get("knockbackHeavy" if reaction == "stagger" else "knockbackLight"))
	var apos: Variant = death_attacker_pos(attacker_id)
	if not apos is Vector3:
		return 0.0
	if BattleSlice.is_player_target(defender_id):
		return _push_player(defender_id, apos, metres)
	if root._creature == null or root._creature.get_instance_state(defender_id) in ["", "dead"]:
		return 0.0
	# #726: a flyer or swimmer holds its own height; the push below snaps y to the ground, so it is not pushed.
	if root._creature.movement_of(defender_id) != root._creature.MOVE_GROUND:
		return 0.0
	var tex: Dictionary = root._creature.get_instance_pos(defender_id)
	var tpos: Vector3 = root._creature.get_instance_position(defender_id)
	var dir := PendingHit.knockback_direction(apos, tpos)
	var moved := knock_distance(defender_id, tpos, dir, metres)
	if moved <= 0.0:
		return 0.0
	# The push is added to the exact {chunk, local} position, so it survives far from the origin.
	var spot: Vector3 = tex["local"] + dir * moved
	root._creature.set_instance_pos(defender_id, WorldPos.normalized({"chunk": tex["chunk"],
		"local": Vector3(spot.x, death_ground(tpos + dir * moved), spot.z)}))
	# #726: the creature's path was planned from where it stood; drop it so the AI re-plans from here.
	if root._creature_ai != null:
		root._creature_ai.forget_path(defender_id)
	return moved

## How far (0.1 m steps, up to `metres`) `defender_id` standing at `tpos` can be pushed along `dir`.
## `ground(Vector3) -> float` is the column top under a spot (unset: the voxel world's).
## #726 — host: a player struck by another player's landed hit is pushed like a creature, away from the attacker and
## only over ground a body can step onto (the death-push rule). The host's own body is placed here; a peer's is
## sent there with a teleport, as the status-effect knockback does. Returns the metres moved.
func _push_player(defender_id: String, apos: Vector3, metres: float) -> float:
	var peer := 0
	var pos: Vector3
	var exact: Dictionary = {}
	if defender_id == "player" or defender_id == root._registry.local_player_id:
		if root._player == null or root._is_client:
			return 0.0
		pos = root._player.get_position()
	else:
		peer = root._registry.get_peer_id(defender_id)
		if peer <= 0 or root._networking == null or not root._networking.has_last_known_state(peer):
			return 0.0   # a peer that never reported has no position to push from (it reads as the origin)
		# The position the host judges the peer at: a teleport it has not reported from yet (bed, waystone) wins
		# over its last report, so the push starts there and never sends it back to the old spot.
		exact = root._networking.get_expected_exact(peer)
		if exact.is_empty():
			exact = root._peer_wiring.peer_exact_pos(peer)
		pos = WorldPos.to_scene(exact, Vector2i.ZERO)
	var spot := player_knock_spot(pos, apos, metres, death_walkable)
	var moved := Vector2(spot.x - pos.x, spot.z - pos.z).length()
	if moved <= 0.0:
		return 0.0
	spot.y = maxf(spot.y, death_ground(spot))
	if peer == 0:
		root._player.spawn_at(spot)
	else:
		# Added to the peer's exact position, so the push holds far from the origin too.
		var local: Vector3 = (exact["local"] as Vector3) + Vector3(spot.x - pos.x, spot.y - pos.y, spot.z - pos.z)
		root._networking.send_teleport(peer, WorldPos.normalized({ "chunk": exact["chunk"], "local": local }))
	return moved

## #726 — where a body at `pos` struck from `apos` ends up: up to `metres` away from the attacker in 0.1 m steps,
## stopping before the first spot `walkable(spot)` refuses. `pos` itself when it cannot move.
static func player_knock_spot(pos: Vector3, apos: Vector3, metres: float, walkable: Callable) -> Vector3:
	var dir := PendingHit.knockback_direction(apos, pos)
	var moved := 0.0
	while dir != Vector3.ZERO and moved + 0.1 <= metres + 0.0001:
		if walkable.is_valid() and not bool(walkable.call(pos + dir * (moved + 0.1))):
			break
		moved += 0.1
	return pos + dir * moved

func knock_distance(defender_id: String, tpos: Vector3, dir: Vector3, metres: float, ground: Callable = Callable()) -> float:
	var moved := 0.0
	while moved + 0.1 <= metres + 0.0001 and dir != Vector3.ZERO:
		var probe := tpos + dir * (moved + 0.1)
		if not knock_walkable(defender_id, Vector3(probe.x, tpos.y, probe.z), ground):
			break
		moved += 0.1
	return moved

## #726: a knock-back step may land on ground the creature can step onto (the death-push rule) and, unless the
## fabric says it swims, not in water (ground below sea level), matching the creature's own path rules.
func knock_walkable(defender_id: String, probe: Vector3, ground: Callable = Callable()) -> bool:
	var top: float = ground.call(probe) if ground.is_valid() else death_ground(probe)
	if top > probe.y + root.KNOCKBACK_STEP_UP:
		return false
	var res: Resource = GameData.CREATURES.get(root._creature.get_instance_creature_id(defender_id), null)
	var swims: bool = res != null and res.get("canSwim") != null and bool(res.get("canSwim"))
	return swims or top >= WorldShape.sea_level()

## Client: wire key -> msec of a player's announced swing that has not had its outcome yet (#726), bounded.
## A refused hit sends no outcome and a peer that left sends nothing more, so an entry only counts for
## SWUNG_KEY_TTL_MS (longer than any clip's impact plus jitter) and stale ones are pruned when the map is full.
var _swung_keys: Dictionary = {}
const MAX_SWUNG_KEYS := 256
const SWUNG_KEY_TTL_MS := 3000

func _note_swung(key: String, now_ms: int) -> void:
	if not _swung_keys.has(key) and _swung_keys.size() >= MAX_SWUNG_KEYS:
		for k in _swung_keys.keys():
			if now_ms - int(_swung_keys[k]) > SWUNG_KEY_TTL_MS:
				_swung_keys.erase(k)
	if _swung_keys.has(key) or _swung_keys.size() < MAX_SWUNG_KEYS:
		_swung_keys[key] = now_ms

## True (and consumed) when `key` announced a swing within SWUNG_KEY_TTL_MS.
func _take_swung(key: String, now_ms: int) -> bool:
	var at: Variant = _swung_keys.get(key, null)
	_swung_keys.erase(key)
	return at != null and now_ms - int(at) <= SWUNG_KEY_TTL_MS

## Client: the host's swing, animated on whatever bodies this client draws.
func _on_combat_hit_synced(attacker_key: String, defender_key: String, outcome: String) -> void:
	if not root._is_client:
		return
	if outcome == "swing":
		_swing(attacker_key)
		_note_swung(attacker_key, Time.get_ticks_msec())
		return
	# A player's swing played when the host announced it, at the click; only a creature's plays with its hit.
	# #726: a peer whose "swing" packet never reached this client (lost, or it came into range mid-swing) swings
	# with its first outcome instead, so a hit is never seen without the blow.
	var swing := attacker_key.begins_with("c:")
	if attacker_key.begins_with("p:"):
		swing = not _take_swung(attacker_key, Time.get_ticks_msec()) and _character_for_key(attacker_key) != root._character.get_player_character()
	var reaction := "stagger" if outcome == "stagger" else "hit"
	_animate_hit(attacker_key, defender_key, outcome, reaction, swing)
	if outcome != "miss" and attacker_key.begins_with("p:") and _character_for_key(attacker_key) == root._character.get_player_character() \
			and root._character.get_player_character() != "":
		_hit_feel(defender_key)

## Phase 312 — client: the host's damage and HP share go to the fight HUD (a bar over the creature, floating numbers).
func _on_combat_hit_detail_synced(attacker_key: String, defender_key: String, outcome: String, damage: float, hp_share: float) -> void:
	if root._is_server or root._player == null or root._creature == null:
		return
	_ensure_hud()
	fight_hud.on_detail(attacker_key, defender_key, outcome, damage, hp_share)

## The scene position of a creature wire key ("c:<id>"), Vector3.INF when it is gone.
func _creature_scene_pos(key: String) -> Vector3:
	var at: Vector3 = root._creature.get_instance_position(key.substr(2))
	return Vector3.INF if at == Vector3.ZERO else at + root._player._origin.value

## The player's own mining swing (the tool swing), when the player strikes a block.
func _on_mine_swing(_position: Vector3, _normal: Vector3, player_id: String, _exact: Dictionary) -> void:
	cancel_pending_swing(player_id)
	if player_id != "" and player_id != "player":
		return
	var iid: String = root._character.get_player_character()
	if iid != "":
		root._character.trigger_attack(iid, RigTree.ATTACK_TOOL, -1.0, false)

## "p:<peer id>" for a player body (the host's own is peer 1), "c:<id>" for a creature.
func _wire_key(id: String) -> String:
	if id == "player" or id == root._registry.local_player_id:
		return "p:1"
	if BattleSlice.is_player_target(id):
		return "p:%d" % root._registry.get_peer_id(id)
	return "c:" + id

## The character instance a wire key names on this machine ("" when it draws no avatar for it).
func _character_for_key(key: String) -> String:
	if not key.begins_with("p:"):
		return ""
	var peer := int(key.substr(2))
	var local_peer: int = root.multiplayer.get_unique_id() if root._is_client and root.is_inside_tree() else 1
	if peer == local_peer:
		return root._character.get_player_character()
	return root._character.get_peer_character(peer)

## Phase 287 — the local attacker's landed hit: camera shake and a 40 ms hit-stop (each an option).
func _hit_feel(d_key: String = "") -> void:
	if root._player != null:
		HitFeel.shake(root._player._camera)
	var iid: String = root._character.get_player_character()
	if iid != "" and root._character._instances.has(iid):
		HitFeel.hit_stop(root._character._instances[iid].get("anim_tree", null))
	# Phase 406: and the struck body with it, a player's or a creature's.
	if d_key.begins_with("p:"):
		var other := _character_for_key(d_key)
		if other != "" and other != iid and root._character._instances.has(other):
			HitFeel.hit_stop(root._character._instances[other].get("anim_tree", null))
	elif d_key.begins_with("c:") and root._creature != null and root._creature.visuals() != null:
		var struck: Dictionary = root._creature.visuals().models.get(d_key.substr(2), {})
		HitFeel.hit_stop(struck.get("tree", null))

## Phase 406 — how hard a blow throws the drawn body, by the reaction it gets.
const PUSH_OF := { "hit": 0.6, "stagger": 1.15 }

## Phase 406 — a landed blow throws the struck body away from the one who struck it. Drawing only: on every machine from
## the same announced hit, nothing is sent and nobody is moved.
func _push_struck(a_key: String, d_key: String, reaction: String) -> bool:
	var from: Variant = _drawn_position(a_key)
	var at: Variant = _drawn_position(d_key)
	if from == null or at == null:
		return false
	var dir: Vector3 = (at as Vector3) - (from as Vector3)
	var strength: float = PUSH_OF.get(reaction, PUSH_OF["hit"])
	if d_key.begins_with("c:"):
		var bodies: Node = root._creature.visuals()
		return bodies != null and bodies.push_body(d_key.substr(2), dir, strength)
	return root._character.push_body(_character_for_key(d_key), dir, strength)

## Where the body of a combat key stands on this machine (world metres), or null when it is not here.
func _drawn_position(key: String) -> Variant:
	if key.begins_with("c:"):
		var id := key.substr(2)
		if root._creature == null or not root._creature._instances.has(id):
			return null
		return root._creature.get_instance_position(id)
	return root._character._instances.get(_character_for_key(key), {}).get("position", null)

## Phase 287 — "stagger" for a hit past the fabric's share of the defender's max health, else "hit".
func reaction_for(defender_id: String, damage: float) -> String:
	var max_hp := 0.0
	if BattleSlice.is_player_target(defender_id):
		if defender_id == "player" or defender_id == root._registry.local_player_id:
			max_hp = root._player.max_hp if root._player != null else 0.0
		else:
			max_hp = root._registry.max_hp_of(defender_id)   # the host's own model of that peer
	elif root._battle != null:
		max_hp = root._battle._field(root._battle._lookup(defender_id), "baseHp", 0.0)
	var res: Resource = GameData.WORLD_SYSTEMS.get("CombatCombos", null)
	return PendingHit.reaction(damage, max_hp, float(res.get("staggerShare")) if res != null else 0.25)

func _animate_hit(a_key: String, d_key: String, outcome: String, reaction: String = "hit", swing: bool = true) -> void:
	if swing and (root._battle == null or root._battle.impact_queue == null or a_key.begins_with("c:")):
		_swing(a_key)   # with impact timing a player's swing played at the click
	# The local body flinches on `player_damaged` (which also covers burns and the like), so a hit on it
	# is skipped here and nobody flinches twice.
	var is_local_body := d_key.begins_with("p:") and _character_for_key(d_key) == root._character.get_player_character()
	# A body killed by this blow (creature or player) goes to its death pose; a queued flinch would
	# replay on respawn.
	if outcome != "miss" and outcome != "kill":
		_push_struck(a_key, d_key, reaction)
		if is_local_body:
			root._character.raise_guard(_character_for_key(d_key))
		else:
			_flinch(d_key, reaction)

## The local body took damage, from any source: flinch. A blow raises the guard in `_animate_hit`.
func _on_local_player_damaged(damage: float, _attacker_id: String, target_id: String) -> void:
	if target_id != "" and target_id != "player" and target_id != root._registry.local_player_id:
		return
	var iid: String = root._character.get_player_character()
	if iid != "":
		root._character.trigger_hit(iid, reaction_for("player", damage) == "stagger", false)

func _swing(key: String) -> void:
	if key.begins_with("c:"):
		root._creature.trigger_attack_animation(key.substr(2))
		return
	var clip := str(_swing_clips.get(key, ""))
	_swing_clips.erase(key)
	var iid := _character_for_key(key)
	if iid != "":
		root._character.trigger_attack(iid, clip)   # "" = this machine's own combo guess

## Client (#726): the host's combo clip for `key`'s next announced swing. Bounded like `_swung_keys`.
func _on_swing_clip_synced(key: String, clip: String) -> void:
	if root._is_client and (_swing_clips.has(key) or _swing_clips.size() < MAX_SWUNG_KEYS):
		_swing_clips[key] = clip

func _flinch(key: String, reaction: String = "hit") -> void:
	if key.begins_with("c:"):
		root._creature.trigger_hit_animation(key.substr(2), reaction)
		return
	var iid := _character_for_key(key)
	if iid != "":
		root._character.trigger_hit(iid, reaction == "stagger")

## Where a swing happened, for the packet's area of interest: the attacker's body, else the target's.
func _event_position(a_key: String, d_key: String) -> Variant:
	for key in [a_key, d_key]:
		if key.begins_with("c:"):
			var at: Vector3 = root._creature.get_instance_position(key.substr(2))
			if at != Vector3.ZERO:
				return at
		elif key.begins_with("p:"):
			var peer := int(key.substr(2))
			if peer == 1:
				return root._player.get_position()
			if root._networking.has_last_known_state(peer):
				return root._networking.get_last_known_state(peer)
	return null

## Phase 37/38 — a combat round landed on a player. The damage is applied by the machine
## that SIMULATES that body: the local body in-process (PlayerSlice listens to this
## signal itself), and a remote peer's body HERE, on the host.
##
## This is the other half of routing rounds by target id (CreatureAI emits the round
## against whoever the creature engaged): the host owns the authoritative simulation and
## therefore knows a creature struck a peer.
##
## Phase 38 — the host no longer takes the peer's word for the outcome. The Phase 37 pass
## forwarded the round and left the peer's HP to the peer's own client, which meant a
## client that simply ignored the packet was unkillable: the host had resolved the round
## itself and then discarded the only evidence it had, and the peer's health reset to
## whatever its client said on the next reconnect or restart. The host now applies the
## hit to its OWN simulation of that peer's health first (`record_simulated_hp`), which
## rides the peer's durable record, and THEN sends the round on as a display update. A
## client that drops it diverges from a truth it does not hold, instead of being the
## truth.
##
## The peer's DECLARED hp is still never believed — `_route_c2h` ignores the `hp` its
## `player_moved` packets carry, and `PlayerRegistry.record_hp` refuses a remote id. Only
## a number this process resolved itself is persisted (see
## `PlayerRegistry.simulated_hp_after_hit`).
##
## The local body is skipped: its damage is already applied in-process by PlayerSlice
## (this signal is emitted by BattleSlice, which PlayerSlice itself listens to), and
## there is no peer to send it to.
func on_player_damaged(damage: float, attacker_id: String, target_id: String) -> void:
	if root._is_client:
		return
	if target_id == "" or target_id == "player" or target_id == root._registry.local_player_id:
		return
	var peer := root._registry.get_peer_id(target_id)
	if peer == 0:
		return   # an offline or unknown target: nobody is simulating that body
	# The host's own resolution: a body it has never modelled starts at full health
	# (an unmodelled body has no evidence behind it, and the peer's word is not
	# evidence — see PlayerRegistry.simulated_hp_after_hit), then the hit lands on the
	# number this process holds.
	var was_downed := PlayerRegistry.is_downed(root._registry.get_hp(target_id))
	var simulated := PlayerRegistry.simulated_hp_after_hit(
		root._registry.get_hp(target_id), damage, root._registry.max_hp_of(target_id))
	root._registry.record_simulated_hp(target_id, simulated)
	root._networking.send_player_damaged(peer, damage, attacker_id, simulated)
	# Phase 157 — the killing blow throws a peer's body like any other: the host picks the spot, the
	# peer's client is teleported there.
	if PlayerRegistry.is_downed(simulated) and not was_downed and root._networking.has_last_known_state(peer):
		var pos: Vector3 = root._networking.get_last_known_state(peer)
		var landing := player_death_landing(attacker_id, pos, damage, root._registry.max_hp_of(target_id))
		if landing != Vector3.ZERO:
			root._networking.send_teleport(peer, WorldPos.from_world(landing.x, landing.y, landing.z))
	# Phase 129 — a downed body loses every effect.
	if root._status != null and PlayerRegistry.is_downed(simulated):
		root._status.clear(target_id)
		for t in root._status.take_dirty():
			push_status_effects(str(t), status_now())

## Client: the host's HP for our body before a hit (Phase 385: both sides must see the same death).
func _on_player_hp_synced(hp: float) -> void:
	if root._is_client and root._player != null:
		adopt_host_hp(root._player, hp)

## A dead body is left to its respawn: `set_hp` would stand it up.
static func adopt_host_hp(body: Object, hp: float) -> void:
	if body.is_alive() and hp > 0.0:
		body.set_hp(hp)

## Phase 178 — a defending player's derived stat for BattleSlice: the local body ("player" or "") reads the
## host's own record, a peer its record by id. Neutral for a target nobody models.
func player_stat(target_id: String, stat_id: String) -> float:
	var pid: String = root._registry.local_player_id if (target_id == "" or target_id == "player") else target_id
	return root._registry.stat_of(pid, stat_id)

## Phase 296 — host: the protection per damage type a player wears, from the registry's worn set (host-validated
## against the pack by `equip_allowed`, never the client's claim).
func armour_of(target_id: String) -> Dictionary:
	var pid: String = root._registry.local_player_id if (target_id == "" or target_id == "player") else target_id
	return EquipmentRules.protection(root._registry.get_equipment(pid), GameData.ITEMS)

func status_now() -> float:
	return float(root.status_clock.call()) if root.status_clock.is_valid() else float(Time.get_ticks_msec()) / 1000.0

## The chunk a status target stands in: the local body, else the peer's recorded position.
func _status_chunk(target_id: String) -> Vector2i:
	if target_id == "player":
		return root._player.get_world_pos()["chunk"]
	return PlayerRegistry.world_pos_of(root._registry.get_record(target_id))["chunk"]

## Phase 129 — host: advance every effect. Damage over time goes through the same host path a creature
## hit takes (`player_damaged` → simulated peer HP), never a client's word; a burn under a weather
## state the table lists in `extinguishedBy` ends.
func tick_status_effects() -> void:
	if root._status == null or root._is_client:
		return
	var now := status_now()
	var weather_of := func(target_id: String) -> String:
		return root._weather.weather_at(_status_chunk(target_id), root._weather.current_hour())
	for ev in root._status.tick(now, weather_of):
		var target: String = ev["target_id"]
		if BattleSlice.is_player_target(target):
			GameBus.player_damaged.emit(float(ev["damage"]), "status:" + str(ev["effect"]), target)
	for target in root._status.take_dirty():
		push_status_effects(str(target), now)

## Send `target`'s effect list to that player ALONE and keep it on the record.
func push_status_effects(target: String, now: float) -> void:
	var effects := root._status.active(target, now)
	if target == "player":
		GameBus.status_effects_synced.emit("player", effects)
		root._registry.record_status_effects(root._registry.local_player_id, effects)
		return
	var peer := root._registry.get_peer_id(target)
	root._registry.record_status_effects(target, effects)
	if peer != 0 and root._networking != null:
		root._networking.send_status_effects(peer, effects)

## Write every live target's remaining time onto its record before a save reads it.
func refresh_status_records() -> void:
	if root._status == null or root._is_client:
		return
	var now := status_now()
	for target in root._status.targets():
		var pid: String = root._registry.local_player_id if target == "player" else str(target)
		if not pid.is_empty():
			root._registry.record_status_effects(pid, root._status.active(target, now))

## Restore a player's saved effects (a join or boot) and tell its body.
func restore_status_effects(target: String, player_id: String) -> void:
	if root._status == null or root._is_client:
		return
	var now := status_now()
	root._status.from_data(target, root._registry.get_status_effects(player_id), now)
	for t in root._status.take_dirty():
		push_status_effects(str(t), now)

func _on_status_player_died(_position: Vector3, _killer_id: String, _landing: Vector3) -> void:
	if root._status != null and not root._is_client:
		root._status.clear("player")
		for t in root._status.take_dirty():
			push_status_effects(str(t), status_now())

## Phase 157 — host: where an attacker stands, for the death push. A creature instance, or "player" (the
## host's own body, by either of its ids). Anything else (a remote peer) is the peer's last reported
## position when known. Null when nothing places the attacker (no player body on a dedicated server).
func death_attacker_pos(attacker_id: String) -> Variant:
	if attacker_id == "player" or (attacker_id != "" and attacker_id == root._registry.local_player_id):
		return root._player.get_position() if root._player != null else null
	for inst in root._creature.get_all_instances():
		if inst["instance_id"] == attacker_id:
			return inst["position"]
	var peer: int = root._registry.get_peer_id(attacker_id)
	if peer != 0 and root._networking.has_last_known_state(peer):
		return root._networking.get_last_known_state(peer)
	return null

## Phase 157 — host: the landing for a player killed by `killer_id` (ZERO on a client or with no push).
func player_death_landing(killer_id: String, pos: Vector3, damage: float, max_hp: float) -> Vector3:
	if root._is_client or killer_id == "":
		return Vector3.ZERO
	return root._battle.death_landing(pos, killer_id, damage, max_hp, root._battle.size_ratio(killer_id, max_hp))

## Phase 157 — a body may land on ground it can step onto (the knockback rule, shared with
## `_on_knockback_requested`).
func death_walkable(probe: Vector3) -> bool:
	return root._voxel.get_voxel_height_at(Vector2(probe.x, probe.z)) <= probe.y + root.KNOCKBACK_STEP_UP

func death_ground(spot: Vector3) -> float:
	return root._voxel.get_voxel_height_at(Vector2(spot.x, spot.z))

## Phase 129 — host: push `target_id` away from `attacker_id`, clamped to walkable ground.
func _on_knockback_requested(target_id: String, attacker_id: String, tiles: int) -> void:
	if root._is_client:
		return
	var src := Vector3.ZERO
	var found := false
	for inst in root._creature.get_all_instances():
		if inst["instance_id"] == attacker_id:
			src = inst["position"]
			found = true
			break
	if not found:
		return
	var peer := 0
	var pos: Vector3
	if target_id == "player":
		pos = root._player.get_position()
	else:
		peer = root._registry.get_peer_id(target_id)
		if peer == 0 or not root._networking.has_last_known_state(peer):
			return   # a peer that never reported has no position to push from (it reads as the origin)
		pos = root._networking.get_last_known_state(peer)
	var spot := StatusEffects.knockback_target(pos, src, tiles, TerrainSlice.TILE_SIZE, death_walkable)
	if spot == pos:
		return
	spot.y = maxf(spot.y, root._voxel.get_voxel_height_at(Vector2(spot.x, spot.z)))
	if peer == 0:
		root._player.spawn_at(spot)
	else:
		root._networking.send_teleport(peer, WorldPos.from_world(spot.x, spot.y, spot.z))

func _on_player_died(death_pos: Vector3, killer_id: String, landing: Vector3) -> void:
	# The host's death push is the body's authoritative position.
	if landing != Vector3.ZERO and root._player != null and not root._is_client:
		root._player.spawn_at(landing)
		root._player.sync_state_now()   # a dead body does not tick: peers would keep the pre-push spot
	var who: String = root._character.get_player_character()
	if who == "":
		return
	# Phase 157 — the death variant follows the hit: killer to body, against the way the avatar faces.
	GameBus.character_death_requested.emit(who, death_clip(who, death_pos, killer_id))

## Phase 157 — the death variant for `who` killed at `death_pos` by `killer_id`: the push variant from
## the killer-to-body direction against the avatar's facing, else the default clip.
func death_clip(who: String, death_pos: Vector3, killer_id: String) -> String:
	var src: Variant = death_attacker_pos(killer_id) if killer_id != "" else null
	var yaw: Variant = root._character.get_character_yaw(who)
	if src is Vector3 and yaw != null:
		return DeathPush.variant(death_pos - (src as Vector3), float(yaw))
	return DeathPush.DEATH_DEFAULT

func _on_player_respawned(_position: Vector3) -> void:
	# The death pose is terminal until reset: without this the avatar lies down for good after a respawn.
	if root._character.get_player_character() != "":
		root._character.reset_locomotion(root._character.get_player_character())
	# Phase 87 — put the body on the exact spawn after rebasing the scene onto its chunk, so a player
	# who died far from the spawn does not land on a quantised far-from-origin float32.
	# Where the body landed, not `respawn_world_pos`: a bed respawn must not be moved back to the original spawn.
	if root._player != null and root._rebase != null:
		var landed: Dictionary = root._player.respawned_at
		if landed.is_empty():
			landed = root._player.respawn_world_pos
		if not landed.is_empty():
			root._rebase.rebase_to(landed["chunk"])
			root._player.place_at_world_pos(landed)
	root._persistence_wiring.lift_after_respawn()
