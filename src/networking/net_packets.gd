extends RefCounted
## Packets: the network profile (and its `--net-profile` boot apply), the client-to-host router `_route_c2h`, the `send_*` helpers for combat, work, gestures, held items, carcasses and admin, the intent forwarders, the receive-side seq dedup in front of the router, the trade-invite party lookup, the block damage broadcast and block-edit validation (reach check included). Methods moved verbatim out of `networking_slice.gd` (Phase 154, renamed Phase 257). `sl` is the owning slice; each moved method keeps a forwarder there. Does not hold: state relay and looks (`net_relay.gd`) or the host session (`net_session.gd`).
## Planned split: suggested, no phase yet: the timed-work handlers (`_work_claimed`, `_work_intent`, `_refuse_work`, `_log_refusal`) and the edit answers to a net_work.gd.

const ClientInput := preload("res://src/networking/client_input.gd")   # Phase 397
const HeldItem := preload("res://src/character/held_item.gd")
const WorkRefusal := preload("res://src/core/work_refusal.gd")
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
var sl: Node
## Phase 228 — the keyed join's verifier (host): no intent but `key_hello` / `key_proof` is read from a peer it has
## not keyed.
const JoinAuth := preload("res://src/networking/join_auth.gd")
var join_auth: RefCounted
## Phase 228 — intents dropped because their peer had not completed the key handshake (the net harness reads it).
var unkeyed_dropped: int = 0
## peer -> true while a key refusal's delayed drop is pending (a disconnect erases it, as ENet may reuse the id).
var _key_refused: Dictionary = {}

func _init(slice: Node) -> void:
	sl = slice
	# A method Callable holds the session by id, not by reference: a lambda capturing `self` would make a cycle and
	# keep this object (and its GameBus connections) alive after the slice is freed.
	join_auth = JoinAuth.new(Callable(sl._m3, "get").bind("host_key"), Callable(sl._m3, "get").bind("dtls_cert_hash"))
	GameBus.block_damaged.connect(_on_block_damaged)

## Phase 135 — apply a named profile. False (nothing changed) for an unknown name. `loopback` turns
## the emulator off; any other profile turns it on. The one-way latency is the profile's, so the
## round trip is twice it (`profile_rtt_ms`).
func apply_profile(name: String) -> bool:
	if not sl.NET_PROFILES.has(name):
		return false
	var p: Dictionary = sl.NET_PROFILES[name]
	sl.net_profile = name
	sl.emulator_latency_ms = float(p["latency_ms"])
	sl.emulator_jitter_ms = float(p["jitter_ms"])
	sl.emulator_loss_rate = float(p["loss_rate"])
	sl.emulator_bandwidth_kbps = float(p["bandwidth_kbps"])
	sl.emulate_network = name != "loopback"
	# The real wire under it is reliable ENet, so a loss the profile models costs a retransmit delay.
	sl.emulator_retransmit = true
	return true

## Phase 135 — apply `--net-profile` from the command line at boot. An unknown name (or a flag with
## no value) is refused: the process exits 2, because a run that fell back to loopback would report a
## pass for a link it never emulated. Returns false on refusal.
func _apply_profile_arg(args: Array) -> bool:
	var name = sl.profile_from_args(args)
	if name == "":
		return true
	if sl.apply_profile(name):
		print("[Networking] link profile: %s" % name)
		return true
	sl.Diag.error("[Networking] unknown --net-profile '%s' (known: %s)" % [name, ", ".join(sl.NET_PROFILES.keys())])
	sl.get_tree().quit(2)
	return false

func _on_block_edit_intent(action: String, position: Vector3, normal: Vector3, material: String, exact: Dictionary, seq: int = 0) -> void:
	if sl._role != sl.Role.CLIENT:
		# Host applies edits directly through the voxel slice; only clients
		# forward intents to the host.
		return
	var packet := {
		"type":     "block_edit_intent",
		"action":   action,
		"normal":   [normal.x, normal.y, normal.z],
		"material": material,
	}
	if seq > 0:
		packet["edit_seq"] = seq   # Phase 263: the prediction the host's answer names
	# Phase 119 — the exact aimed point rides the wire when the sender holds one, not a float32 position
	# quantised to metres far from the origin.
	if sl._is_exact_pos(exact) and sl.WorldPos.is_plausible_pos(exact):
		packet["pk"] = sl.WorldPos.pos_to_packet_text(exact)
	else:
		packet["position"] = sl.WorldPos.to_wire(position)
	sl._broadcast(packet)

## peer_id -> { budget: metres of travel earned and unspent, msec: last report, pulled: last pull-back }.
var speed_ledger: Dictionary = {}
const SPEED_BUDGET_SECONDS := 1.0
## Phase 235 — `(peer_id) -> bool`: whether only the on-foot cap binds `peer` (no mount or carried body). A client's
## own respawn (a death is resolved on its client) moves its body with no host teleport behind it, so on foot one jump
## past `RELOCATE_M` is a relocation, not travel: the ledger starts again from it. Travel at any pace under it (a
## walker claiming road speed off road) is still judged. Unset: every jump is judged (the mounted and carry caps).
var peer_relocates: Callable = Callable()
const RELOCATE_M := 32.0
## One accepted relocation per peer per this long: a client cannot string 'respawns' together to outrun the cap.
const RELOCATE_MIN_MSEC := 10000
var _relocated_msec: Dictionary = {}
## #474 — a report that arrives after a lag stall may cover the stall's travel, up to this many seconds of it,
## so a legit carrier is not pulled back by its catch-up report. Average speed stays capped.
const SPEED_STALL_SECONDS := 3.0
const SPEED_PULLBACK_MIN_MS := 250
## Phase 235 — peer -> { pos: scene Vector3 (chunk-zero frame), msec, pullback }: where the host last teleported the
## peer, for the ledger. Kept for TELEPORT_ARRIVAL_GRACE_MSEC, longer than the slice's `TELEPORT_PENDING_MSEC`: a client
## may build the ground it lands on for several seconds before its first report from there, and that arrival is still
## not travel. Only a report within `TELEPORT_ARRIVED_M` of the host's own target is let through.
var teleport_arrivals: Dictionary = {}
const TELEPORT_ARRIVAL_GRACE_MSEC := 15000

## Phase 235 — the host teleported `peer` to `position` ({chunk, local}); `pullback` marks the ledger's own pull-back.
func note_teleport(peer: int, position: Dictionary, pullback: bool = false) -> void:
	teleport_arrivals[peer] = { "pos": sl.WorldPos.to_scene(position, Vector2i.ZERO), "msec": Time.get_ticks_msec(),
		"pullback": pullback }

## Issue #426 — the position the host accepts for `peer` when its report outruns `peer_speed_cap`, or null when the
## report stands (no cap, first report, or within the earned travel budget). The peer is pulled back with a
## teleport, at most once per SPEED_PULLBACK_MIN_MS. Horizontal travel only.
func _clamp_to_speed_cap(peer: int, pos: Vector3) -> Variant:
	if not sl.peer_speed_cap.is_valid() or not sl.has_last_known_state(peer):
		speed_ledger.erase(peer)
		return null
	var cap: float = float(sl.peer_speed_cap.call(peer))
	if cap <= 0.0:
		speed_ledger.erase(peer)
		return null
	var now := Time.get_ticks_msec()
	# Phase 235 — a report that has arrived at the spot the host itself just teleported the peer to (a waystone, a
	# respawn, an admin move) is not travel: the ledger starts again from it. Reports still in flight from before the
	# teleport, or anywhere else, are judged as usual (so a pull-back's own teleport never lets a cheat through).
	var pending: Variant = teleport_arrivals.get(peer, null)
	if pending is Dictionary and now - int(pending["msec"]) > TELEPORT_ARRIVAL_GRACE_MSEC:
		teleport_arrivals.erase(peer)
	elif pending is Dictionary and not bool(pending["pullback"]):
		var target: Vector3 = pending["pos"]
		if Vector2(pos.x - target.x, pos.z - target.z).length() <= sl.TELEPORT_ARRIVED_M:
			teleport_arrivals.erase(peer)
			speed_ledger.erase(peer)
			return null
	var max_budget: float = cap * SPEED_BUDGET_SECONDS
	var led: Dictionary = speed_ledger.get(peer, { "budget": max_budget, "msec": now, "pulled": now - SPEED_PULLBACK_MIN_MS })
	var elapsed := float(now - int(led["msec"])) / 1000.0
	var limit := maxf(max_budget, cap * minf(elapsed, SPEED_STALL_SECONDS))
	var budget := minf(float(led["budget"]) + cap * elapsed, limit)
	led["msec"] = now
	var from: Vector3 = fold_nearest(sl.get_last_known_state(peer), pos)
	var gap := Vector2(pos.x - from.x, pos.z - from.z)
	if gap.length() > RELOCATE_M and peer_relocates.is_valid() and bool(peer_relocates.call(peer)) \
			and now - int(_relocated_msec.get(peer, -RELOCATE_MIN_MSEC)) >= RELOCATE_MIN_MSEC:
		_relocated_msec[peer] = now
		speed_ledger.erase(peer)
		return null
	if gap.length() <= budget:
		led["budget"] = budget - gap.length()
		speed_ledger[peer] = led
		return null
	led["budget"] = 0.0
	var accepted := Vector3(from.x + gap.x / gap.length() * budget, pos.y, from.z + gap.y / gap.length() * budget)
	if now - int(led["pulled"]) >= SPEED_PULLBACK_MIN_MS:
		led["pulled"] = now
		var back: Dictionary = sl.WorldPos.from_world(accepted.x, accepted.y, accepted.z)
		if sl.send_teleport(peer, back):
			# Phase 235 — the pull-back's own arrival is not a fresh start: the ledger keeps judging it.
			note_teleport(peer, back, true)
	speed_ledger[peer] = led
	return accepted

## Phase 235 — `from` as the body a client that folded (`PeerWiring.fold_local_player`: the antimeridian lap or a
## pole) has it: of `from` and its folded twins, the one nearest `pos`. A fold moves the body to the same ground
## under another name, so travel through it is measured, not the lap.
static func fold_nearest(from: Vector3, pos: Vector3) -> Vector3:
	var best := from
	var best_d := Vector2(pos.x - from.x, pos.z - from.z).length()
	var lap := Vector3(float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS, 0.0, 0.0)
	for twin: Vector3 in [from + lap, from - lap, TerrainSlice.fold_world_vec_like(from, true, 1),
			TerrainSlice.fold_world_vec_like(from, true, -1)]:
		var d := Vector2(pos.x - twin.x, pos.z - twin.z).length()
		if d < best_d:
			best = twin
			best_d = d
	return best

## Phase 37 — host → one client: a creature struck THIS player. Damage is applied by
## the machine that simulates the body (`PlayerSlice` on the peer's own client, which
## owns its HP), so the host sends the round's outcome rather than trying to hold a
## peer's health it cannot verify (`PlayerRegistry.record_hp` refuses a
## client-declared HP for the same reason). Peer-scoped, like `send_own_state`: one
## player's damage is not world state.
## Phase 196 — host → one peer: its resting pose regained `amount` HP on the host's clock (restRegen). The
## peer's client owns its HP, so the heal is applied there; peer-scoped like `send_player_damaged`.
func send_player_healed(peer_id: int, amount: float) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_player_healed called on non-host — dropped")
		return
	sl._deliver(peer_id, { "type": "player_healed", "amount": amount })

## Host → one peer: that peer's swing killed a creature of species `creature_id` ("" when unknown). Its client
## resolves no rounds, so this is how its tutorial learns of the kill. Peer-scoped, never world state.
func send_creature_killed(peer_id: int, creature_id: String) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_creature_killed called on non-host — dropped")
		return
	sl._deliver(peer_id, { "type": "creature_killed", "creature": creature_id })

func send_player_damaged(peer_id: int, damage: float, attacker_id: String) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_player_damaged called on non-host — dropped")
		return
	sl._deliver(peer_id, {
		"type":        "player_damaged",
		"damage":      damage,
		"attacker_id": attacker_id,
	})

## Phase 156 — host → clients in range of `position`: one swing resolved, so each client can animate the
## attacker and the target. Keys are "p:<peer id>" (a player; the host's own body is peer 1) or
## "c:<creature id>"; nothing else rides along, so no identity leaves the host and the only health is a creature's HP share (Phase 312). Animation
## only: a client never reads damage or outcome from it as game state.
func send_combat_hit(attacker_key: String, defender_key: String, outcome: String, position: Vector3, clip: String = "", damage: float = -1.0, hp_share: float = -1.0) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_combat_hit called on non-host — dropped")
		return
	var msg := {
		"type": "combat_hit",
		"a":    attacker_key,
		"d":    defender_key,
		"o":    outcome,
	}
	if clip != "":
		msg["c"] = clip   # #726: the combo clip of a "swing", so viewers play the host's step
	# Phase 312: the host's damage and the creature's HP share after the hit, for the viewers' bar and numbers.
	if damage >= 0.0:
		msg["m"] = wire_damage(damage)
	if hp_share >= 0.0:
		msg["h"] = wire_share(hp_share)
	sl._broadcast_aoi(msg, position)

## Phase 321 — the damage as it goes on the wire (a tenth of a point). A positive hit never rounds to 0.0, which a
## client reads as Blocked; the host's own readout takes the same figure.
static func wire_damage(damage: float) -> float:
	if damage < 0.0:
		return -1.0
	var d := snappedf(damage, 0.1)
	return maxf(d, 0.1) if damage > 0.0 else d

## Phase 321 — an HP share as it goes on the wire (hundredths).
static func wire_share(share: float) -> float:
	return snappedf(clampf(share, 0.0, 1.0), 0.01) if share >= 0.0 else -1.0

## Phase 321 — host → one client: the damage figure of a creature's hit on that client's own player. Only the struck
## peer gets it (the hit itself is still announced to the area for animation, with no numbers). It carries the same
## fields as the numbers of `combat_hit`.
func send_combat_damage(peer_id: int, attacker_key: String, defender_key: String, outcome: String, damage: float) -> void:
	if sl._role != sl.Role.HOST or not sl._connected() or peer_id <= 1 or damage < 0.0:
		return
	sl._deliver(peer_id, { "type": "combat_dmg", "a": attacker_key, "d": defender_key, "o": outcome, "m": wire_damage(damage) })

## Phase 321 — host → the aiming client only: the HP share of the creature it aims at.
func send_aim_share(peer_id: int, creature_key: String, share: float) -> void:
	if sl._role != sl.Role.HOST or not sl._connected() or peer_id <= 1 or share < 0.0:
		return
	sl._deliver(peer_id, { "type": "aim_share", "d": creature_key, "h": wire_share(share) })

## Phase 321 — client → host: the creature the player aims at ("" = none). It names only the target; the host binds
## the player to the connection and checks reach and rate.
func forward_aim_intent(instance_id: String, _player_id: String) -> void:
	if sl._role != sl.Role.CLIENT:
		return
	sl._broadcast({ "type": "aim_target", "instance_id": instance_id })

## Phase 281 — host → clients in range of `position`: peer `subject_peer` (the host's own body is peer 1) started
## working (`kind` is a work kind) or stopped (""). Animation only.
func send_work_anim(subject_peer: int, kind: String, position: Vector3) -> void:
	if sl._role != sl.Role.HOST:
		return
	sl._broadcast_aoi({ "type": "work_anim", "p": subject_peer, "k": kind }, position)

## #629 — host → clients in range of `position` (the worker): the work mark on target `key` started for `duration`
## seconds, or stopped (0). Presentation only; the viewer validates both fields.
func send_work_mark(key: String, duration: float, position: Vector3, done: float = 0.0) -> void:
	if sl._role != sl.Role.HOST:
		return
	sl._broadcast_aoi({ "type": "work_mark", "k": key, "d": duration, "f": done }, position)

## Phase 159 — host → clients in range of `position`: peer `subject_peer` (the host's own body is peer 1)
## started `gesture_id`, or stood up (""). Animation only; the actor's own client is in range of itself.
## Phase 196 — `lift` (>= 0) is the seat rise the host resolved for a Sit, so every viewer shows the same one.
func send_gesture(subject_peer: int, gesture_id: String, position: Vector3, lift: float = -1.0) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_gesture called on non-host — dropped")
		return
	sl._broadcast_aoi(_gesture_packet(subject_peer, gesture_id, lift), position)

func _gesture_packet(subject_peer: int, gesture_id: String, lift: float) -> Dictionary:
	var packet := { "type": "gesture", "peer_id": subject_peer, "g": gesture_id }
	if lift >= 0.0:
		packet["l"] = lift
	return packet

## Phase 280 — host → clients in range of `position`: peer `subject_peer` (the host's own body is peer 1)
## holds `item_id` in the hand ("" for nothing). The holder's own client is in range of itself.
func send_held_item(subject_peer: int, item_id: String, position: Vector3) -> void:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_held_item called on non-host — dropped")
		return
	sl._broadcast_aoi({ "type": "held", "peer_id": subject_peer, "i": item_id }, position)

## Phase 314 — host → the holder's own client: the item the host says its player holds ("" for empty hands). Sent
## straight to that peer, never through the AOI (the host may not have the holder's position yet), so the client's
## work checks read the host's hand.
func send_own_held(peer_id: int, item_id: String) -> void:
	if sl._role != sl.Role.HOST or not sl._connected() or peer_id <= 1:
		return
	sl._deliver(peer_id, { "type": "held_own", "i": item_id })

## Phase 280 — client: forward the selected hotbar item; the host binds it to the connection's player.
func _on_held_item_intent(item_id: String, _player_id: String) -> void:
	if sl._role == sl.Role.CLIENT:
		sl._broadcast({ "type": "held_intent", "i": item_id })

## Phase 280 — host: a peer just bound its identity; tell it what the players inside its AOI hold
## (`held` is peer id -> item id).
func send_peer_held_to(peer_id: int, held: Dictionary) -> void:
	if sl._role != sl.Role.HOST or not sl._connected():
		return
	var center = sl._joiner_aoi_center(peer_id)
	for subject in held:
		var o := int(subject)
		if o == peer_id or not sl._has_subject_position(o) or center.distance_to(sl._subject_position(o)) > sl.AOI_RADIUS:
			continue
		sl._deliver(peer_id, { "type": "held", "peer_id": o, "i": str(held[subject]) })

## Phase 159 — host: a peer just bound its identity; tell it the poses held by the players inside its AOI
## (`poses` is peer id -> gesture id, the host's own body as peer 1), so a late joiner sees them seated.
## `lifts` (peer id -> seat rise, Phase 196) carries the host-resolved lift of a Sit.
func send_peer_gestures_to(peer_id: int, poses: Dictionary, lifts: Dictionary = {}) -> void:
	if sl._role != sl.Role.HOST or not sl._connected():
		return
	var center = sl._joiner_aoi_center(peer_id)
	for subject in poses:
		var o := int(subject)
		if o == peer_id or not sl._has_subject_position(o) or center.distance_to(sl._subject_position(o)) > sl.AOI_RADIUS:
			continue
		sl._deliver(peer_id, _gesture_packet(o, str(poses[subject]), float(lifts.get(subject, -1.0))))

## Phase 161 — host → clients in range of the body: its record (position, remaining entries, carrier).
func send_carcass(record: Dictionary) -> void:
	if sl._role != sl.Role.HOST:
		return
	var p: Vector3 = record["position"]
	sl._broadcast_aoi({ "type": "carcass", "id": record["id"], "creature": record["creature"], "pos": [p.x, p.y, p.z],
		"entries": record["entries"], "carrier": record["carrier"], "mode": record["mode"], "mass": record["mass"],
		"remaining": record["remaining"] }, p)

func send_carcass_removed(carcass_id: String, only_peer: int = 0) -> void:
	if sl._role != sl.Role.HOST or not sl._connected():
		return
	if only_peer != 0:
		sl._deliver(only_peer, { "type": "carcass_removed", "id": carcass_id })
		return
	for peer in sl._connected_peers():
		sl._deliver(int(peer), { "type": "carcass_removed", "id": carcass_id })

## Phase 161 — host: a peer that just bound its identity learns the bodies inside its AOI.
## Returns the ids it sent.
func send_carcasses_to(peer_id: int, records: Array) -> Array:
	var sent: Array = []
	if sl._role != sl.Role.HOST or not sl._connected():
		return sent
	var center = sl._joiner_aoi_center(peer_id)
	for r in records:
		if center.distance_to(r["position"]) <= sl.AOI_RADIUS:
			var p: Vector3 = r["position"]
			sl._deliver(peer_id, { "type": "carcass", "id": r["id"], "creature": r["creature"], "pos": [p.x, p.y, p.z],
				"entries": r["entries"], "carrier": r["carrier"], "mode": r["mode"], "mass": r["mass"], "remaining": r["remaining"] })
			sent.append(r["id"])
	return sent

func send_carry_state(peer_id: int, carrying: bool, speed_factor: float) -> void:
	if sl._role == sl.Role.HOST and sl._connected():
		sl._deliver(peer_id, { "type": "carry_state", "carrying": carrying, "factor": speed_factor })

## Phase 182 — the admin packets a host sends one client: `admin_moves` { speed, fly } (`/speed`, `/fly`),
## `admin_heal` (`/heal`) and `admin_status` { admin } (the admins file changed mid-session).
const ADMIN_PACKETS := ["admin_moves", "admin_heal", "admin_status"]

## Phase 182 — host → every client: the world was regenerated; each drops what it holds of the old ground.
func broadcast_world_regen() -> void:
	if sl._role == sl.Role.HOST and sl._connected():
		sl._broadcast({ "type": "world_regen" })

## Phase 182 — host → one client: an admin packet of `kind` carrying `fields`. True when sent.
func send_admin(peer_id: int, kind: String, fields: Dictionary = {}) -> bool:
	if not (kind in ADMIN_PACKETS) or sl._role != sl.Role.HOST or not sl._connected() or not sl._connected_peers().has(peer_id):
		return false
	var packet := fields.duplicate()
	packet["type"] = kind
	return sl._deliver(peer_id, packet)

## Phase 36 — per-peer client → host token bucket. `now_ms` is an argument (not a
## clock read) so the rule is testable without waiting: the same shape the
## emulator's `_sample_remote_state_at` uses. Returns true when a token was
## available and the packet may be routed, false when the bucket is empty and the
## packet is dropped.
##
## Refill is continuous (elapsed ms × RATE_BUCKET_REFILL_PER_SEC) and capped at
## RATE_BUCKET_CAPACITY, so an idle peer always has a full burst waiting and a
## flooding one is held to the sustained rate. The bucket is created on a peer's
## first packet with a full capacity — the join burst (handshake + first snapshot
## request + first movement packets) is exactly what that burst is for.
func _allow_packet(peer_id: int, now_ms: float) -> bool:
	if not sl._rate_buckets.has(peer_id):
		sl._rate_buckets[peer_id] = { "tokens": sl.RATE_BUCKET_CAPACITY, "at_ms": now_ms }
	var bucket: Dictionary = sl._rate_buckets[peer_id]
	var elapsed: float = maxf(0.0, now_ms - float(bucket["at_ms"]))
	bucket["at_ms"] = now_ms
	bucket["tokens"] = minf(
		sl.RATE_BUCKET_CAPACITY,
		float(bucket["tokens"]) + elapsed * 0.001 * sl.RATE_BUCKET_REFILL_PER_SEC
	)
	if float(bucket["tokens"]) < 1.0:
		var last_warn: float = float(sl._rate_warn_ms.get(peer_id, -sl.SEQ_GAP_WARN_INTERVAL_MS))
		if now_ms - last_warn >= sl.SEQ_GAP_WARN_INTERVAL_MS:
			sl._rate_warn_ms[peer_id] = now_ms
			ClientInput.warn("rate", "NetworkingSlice: peer %d exceeded the client packet rate — dropping" % peer_id)
		return false
	bucket["tokens"] = float(bucket["tokens"]) - 1.0
	return true

## Phase 178 — a client packet carried attribute values (the host owns attributes): count it, warn at most once per
## peer per interval.
func refuse_attribute_claim(sender: int, now_ms: float = -1.0) -> void:
	sl.attributes_refused += 1
	if now_ms < 0.0:
		now_ms = float(Time.get_ticks_msec())
	if now_ms - float(sl._attribute_refusal_warn_ms.get(sender, -sl.MALFORMED_WARN_INTERVAL_MS)) < sl.MALFORMED_WARN_INTERVAL_MS:
		return
	sl._attribute_refusal_warn_ms[sender] = now_ms
	ClientInput.warn("attributes", "NetworkingSlice: peer %d sent attribute values — refused (the host owns attributes)" % sender)

## Phase 297 — a join or character-list intent must name this host's protocol. One that does not (an older or newer
## client, or one from before Phase 297 that names none) is answered once with `protocol_refused` and the peer is
## dropped shortly after, so the refusal reaches it first. The intent itself is never acted on.
## #706 — it must also name this host's build (`game_version`, a short String checked by `ServerStatus.valid_version`):
## another build, or a missing or malformed field, is refused the same way, and the refusal names the host's build so
## the client can show both. Nothing the client claims is used beyond refusing it.
const PROTOCOL_DROP_DELAY := 0.5
var _protocol_refused: Dictionary = {}
## #706 — every peer refused by the build check since boot (the net harness reads it; never reset).
var refused_total: int = 0
func protocol_ok(sender: int, payload: Dictionary) -> bool:
	var claimed: Variant = payload.get("protocol", null)
	var own: int = sl._m3.ServerStatus.PROTOCOL_VERSION
	var own_version: String = sl._m3.ServerStatus.game_version()
	var claimed_version: String = sl._m3.ServerStatus.valid_version(payload.get("game_version", null))
	if (claimed is int or claimed is float) and int(claimed) == own and claimed_version == own_version:
		return true
	if _protocol_refused.has(sender):
		return false
	if _protocol_refused.size() > 256:
		_protocol_refused.clear()
	_protocol_refused[sender] = true
	refused_total += 1
	ClientInput.warn("protocol", "NetworkingSlice: peer %d speaks protocol %s build '%s', this host %d build '%s' — refused" % [sender,
		ClientInput.clip(claimed), claimed_version, own, own_version])
	sl._deliver(sender, { "type": "protocol_refused", "protocol": own, "game_version": own_version })
	if sl.is_inside_tree() and sl._peer != null:
		var peer: ENetMultiplayerPeer = sl._peer
		sl.get_tree().create_timer(PROTOCOL_DROP_DELAY + _emulated_backlog_s(sender)).timeout.connect(func() -> void:
			# Still the refused connection (a disconnect erases the mark, and ENet may reuse the id after it); the slice
			# may be gone already (a listen host that left to the menu).
			if not is_instance_valid(sl) or not is_instance_valid(peer):
				return
			if _protocol_refused.has(sender) and sl._peer == peer \
					and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
				peer.disconnect_peer(sender))
	return false

## Seconds until the link emulator (Phase 135) has handed every packet queued for `peer` to ENet; 0 without
## emulation. The refusal waits in that queue (latency, jitter, a retransmit under loss) while the drop is a real
## ENet disconnect, so without this wait the drop overtook the refusal and the client saw a bare disconnect.
func _emulated_backlog_s(peer: int) -> float:
	var last := 0.0
	for e in sl._pending:
		if int(e["peer_id"]) == peer:
			last = maxf(last, float(e["at_ms"]))
	return maxf(0.0, last - float(Time.get_ticks_msec())) / 1000.0

## Phase 228 — the key handshake (`JoinAuth`): a hello is answered with a challenge, a proof with `key_accepted`
## or `key_refused` and a reason. A proof the verifier accepts is handed to the registry (`bind_key`), which may
## still refuse it (`legacyBound`). A refused peer is dropped shortly after, so the refusal reaches it first.
func _on_key_packet(sender: int, ptype: String, payload: Dictionary) -> void:
	var address := _peer_address(sender)
	var out: Dictionary
	if ptype == "key_hello":
		out = join_auth.hello(sender, address, payload.get("algorithm", null), payload.get("public_key", null))
		if out.has("challenge"):
			var c: Dictionary = out["challenge"]
			c["type"] = "key_challenge"
			sl._deliver(sender, c)
			return
	else:
		out = join_auth.proof(sender, address, payload.get("host_fp", null), payload.get("nonce", null), payload.get("signature", null))
		if out.has("fingerprint") and not out.has("again"):
			var legacy: Variant = payload.get("legacy_id", "")
			var legacy_id: String = str(legacy).left(96) if legacy is String and sl.player_registry != null \
					and sl.player_registry.looks_like_player_id(str(legacy).left(96)) else ""
			var refusal := ""
			if sl.player_registry != null and "accounts" in sl.player_registry:
				refusal = sl.player_registry.accounts.bind_key(sender, str(out["fingerprint"]), legacy_id)
			if refusal != "":
				out = join_auth.revoke(sender, address, refusal)
	if out.has("reason"):
		var reason := str(out["reason"])
		ClientInput.warn("key_refused", "NetworkingSlice: peer %d key handshake refused (%s)" % [sender, reason])
		sl._deliver(sender, { "type": "key_refused", "reason": reason })
		if reason != "keyInUse":
			_drop_later(sender)
		elif out.has("evict"):
			_evict_stale(int(out["evict"]), sender)
		return
	_key_refused.erase(sender)
	sl._deliver(sender, { "type": "key_accepted" })

## Phase 228 — a key's holder proved it on a new connection while its old one is still live here: drop the old one.
## Its ENet timeout is cut first, so a dead client (crashed, link gone) is let go in about a second instead of ENet's
## default 5-30 s; the disconnect then comes through the usual `peer_disconnected` path and its cleanup.
const EVICT_TIMEOUT_MS := 1000

func _evict_stale(old_peer: int, new_peer: int) -> void:
	if not (sl._peer is ENetMultiplayerPeer):
		return
	var mp := sl._peer as ENetMultiplayerPeer
	var p: ENetPacketPeer = mp.get_peer(old_peer)
	if p == null:
		return
	ClientInput.warn("key_evict", "NetworkingSlice: peer %d's key proved itself on a new connection — dropping peer %d" % [new_peer, old_peer])
	p.set_timeout(1, EVICT_TIMEOUT_MS / 2, EVICT_TIMEOUT_MS)
	mp.disconnect_peer(old_peer)

## The address a peer connected from ("peer:<id>" without a live ENet peer: a test's router call).
func _peer_address(sender: int) -> String:
	if sl._peer is ENetMultiplayerPeer:
		var p: ENetPacketPeer = (sl._peer as ENetMultiplayerPeer).get_peer(sender)
		if p != null:
			return p.get_remote_address()
	return "peer:%d" % sender

## Disconnect a refused peer after its refusal has left (the link emulator's queue included).
func _drop_later(sender: int) -> void:
	if not sl.is_inside_tree() or sl._peer == null:
		return
	if _key_refused.size() > 256:
		_key_refused.clear()
	_key_refused[sender] = true
	var peer: ENetMultiplayerPeer = sl._peer
	sl.get_tree().create_timer(PROTOCOL_DROP_DELAY + _emulated_backlog_s(sender)).timeout.connect(func() -> void:
		if not is_instance_valid(sl) or not is_instance_valid(peer) or sl._peer != peer or not _key_refused.has(sender) \
				or join_auth.is_keyed(sender):
			return
		_key_refused.erase(sender)
		if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and peer.get_peer(sender) != null:
			peer.disconnect_peer(sender))

func _drop_unkeyed(sender: int, ptype: String) -> void:
	unkeyed_dropped += 1
	ClientInput.warn("unkeyed", "NetworkingSlice: %s from peer %d before its key handshake — dropped" % [ClientInput.clip(ptype), sender])

## Route a client → host packet. Only client-originated types are accepted;
## host-only types sent by a malicious client are dropped and logged.
func _route_c2h(sender: int, payload: Dictionary) -> void:
	# Phase 178 — the host owns attributes and growth: a packet that carries values for them (as its own type, or
	# smuggled beside another) is refused and counted, and any other fields it carries are not read.
	if payload.has("attributes") or payload.has("attribute_growth") or payload.has("attribute_xp") \
			or str(payload.get("type", "")) == "attributes_intent":
		refuse_attribute_claim(sender)
		return
	var ptype := str(payload.get("type", ""))
	var bad := ClientInput.fault(payload)
	if bad != "":
		ClientInput.warn("field", "NetworkingSlice: %s from peer %d has an unusable '%s' — dropped" % [ClientInput.clip(ptype), sender, bad])
		return
	if (ptype == "join_intent" or ptype == "roster_intent" or ptype == "key_hello") and not protocol_ok(sender, payload):
		return
	if ptype == "key_hello" or ptype == "key_proof":
		_on_key_packet(sender, ptype, payload)
		return
	# A peer bound to a player is keyed too (a join needs a key); the bound half only lets an in-process caller that
	# bound a peer directly (`set_player_id`) route its intents.
	if not join_auth.is_keyed(sender) and sl.get_player_id(sender) == "":
		_drop_unkeyed(sender, ptype)
		return
	match ptype:
		"bake_request":
			sl._m3.bake.on_request(sender, payload)   # Phase 302: bounded and rate-limited there
		"join_intent":
			# Phase 33 — the registry owns resolution; the host answers with player_joined.
			# Phase 53 — a first join may carry a friend's handle to spawn beside.
			if sl.player_registry != null and sl.player_registry.has_method("note_friend_code"):
				sl.player_registry.note_friend_code(sender, str(payload.get("friend_code", "")))
			# Phase 226 — the claim is the account; `character` names which of its characters to enter.
			if sl.player_registry != null and "accounts" in sl.player_registry:
				sl.player_registry.accounts.note_character_choice(sender, str(payload.get("character", "")).left(96))
				sl.player_registry.accounts.note_profile_choice(sender, payload.get("profile", null))   # Phase 364: checked there
			# Phase 230 — progress deltas the client presents; the host decides what they are worth once it is bound.
			if sl._m3.portability != null and payload.get("deltas") is Array and (payload["deltas"] as Array).size() <= 300:
				sl._m3.portability.note_presented(sender, payload["deltas"], JSON.stringify(payload["deltas"]).length())
			# Phase 228 — the account comes from the key the connection proved, never from a claim on the wire.
			GameBus.player_join_intent.emit(sender, "")
		"roster_intent":
			# Phase 226 — the character list: list, create or delete, before (or after) entering the world. Only
			# the fields each op reads are passed on, capped; the roster wiring resolves the account and the rate.
			var op := str(payload.get("op", ""))
			if op in ["list", "create", "delete"]:
				GameBus.character_roster_intent.emit(op, {
					"id": str(payload.get("id", "")).left(96),
					"confirm": str(payload.get("confirm", "")).left(64),
				}, sender)
		"player_moved":
			# Phase 86 — a position that does not decode is refused, not read as the origin: the
			# previous last-known state stands.
			# Phase 119 — the packet is decoded and validated here, once, before any consumer
			# (`aoi_region` included) sees a number from it: a truncated, non-finite or implausible
			# position is refused, with one throttled warning per peer.
			# The compact position is decoded ONCE (`WorldPos.compact_decodes` counts them).
			var exact = sl.WorldPos.pos_from_packet(payload)
			if exact.is_empty() and (payload.has("pk") or not sl.WorldPos.is_wire(payload.get("position", null))):
				sl._warn_malformed_position(sender)
				return
			var pos = sl.WorldPos.to_scene(exact, Vector2i.ZERO) if not exact.is_empty() \
					else sl.WorldPos.from_wire(payload.get("position", null), Vector3.ZERO)
			# The packet also carries the peer's self-declared `hp` / `max_hp`,
			# used for its own display. The host deliberately keeps NO durable
			# copy of THAT value: it is client-declared and cannot be verified
			# here, so persisting it made health a restart-proof cheat (see
			# PlayerRegistry.record_hp). Phase 38 — a peer's health IS durable
			# now, but only from the number the host resolved itself
			# (record_simulated_hp, via combat_wiring.on_player_damaged); the
			# declared half still has no door. Position is the other half the
			# host retains, and only so a reconnect can resume from it.
			# Phase 130 — the host decides immobilization itself: a held peer's report is dropped
			# (its first report is kept, so it still has a position to be held at).
			if sl.has_last_known_state(sender) and sl.peer_held.is_valid() and bool(sl.peer_held.call(sender)):
				return
			var capped = _clamp_to_speed_cap(sender, pos)
			if capped != null:
				pos = capped
				exact = {}
			sl._inbound_exact = exact
			GameBus.remote_player_state.emit(sender, pos)
			sl._inbound_exact = {}
		"craft_intent":
			# A remote peer's craft must resolve against ITS OWN inventory (crafting
			# is per-player now that each player persists one). The identity comes
			# from the connection, never from the payload: a client cannot name
			# whose inventory it crafts against.
			var crafter = sl._actor_id(sender)
			if crafter == "":
				sl._refuse_unhandshaked(sender, "craft_intent")
				return
			GameBus.craft_intent.emit(str(payload.get("recipe_id", "")), crafter)
		"repair_intent":
			# Phase 34 — the same identity rule as craft_intent: the repairing
			# player is the one bound to THIS connection, so a client cannot name
			# whose tool it repairs or whose materials it spends.
			var repairer = sl._actor_id(sender)
			if repairer == "":
				sl._refuse_unhandshaked(sender, "repair_intent")
				return
			GameBus.repair_intent.emit(str(payload.get("item_id", "")), repairer)
		"research_intent":
			# Phase 34 — and the same for research: whose tree moves is decided by
			# the connection, never by the payload.
			var researcher = sl._actor_id(sender)
			if researcher == "":
				sl._refuse_unhandshaked(sender, "research_intent")
				return
			GameBus.research_intent.emit(str(payload.get("tech_id", "")), researcher)
		"waystone_travel_intent":
			# Phase 125 — who travels is the connection's player, never a name in the payload.
			var traveller = sl._actor_id(sender)
			if traveller == "":
				sl._refuse_unhandshaked(sender, "waystone_travel_intent")
				return
			GameBus.waystone_travel_intent.emit(str(payload.get("from", "")).left(64), str(payload.get("to", "")).left(64), traveller)
		"bed_place_intent":
			# Phase 185 — whose bed it is is the connection's player; the offset is checked by BedSlice.
			var sleeper = sl._actor_id(sender)
			if sleeper == "":
				sl._refuse_unhandshaked(sender, "bed_place_intent")
				return
			var raw_off: Variant = payload.get("offset", null)
			if not (raw_off is Array) or (raw_off as Array).size() != 3:
				return
			var comps: Array = raw_off
			for c in comps:
				if not ((c is float or c is int) and is_finite(float(c))):
					return
			GameBus.bed_place_intent.emit(Vector3(float(comps[0]), float(comps[1]), float(comps[2])), sleeper)
		"settlement_intent":
			# Phase 140 — who acts is the connection's player. Only short scalar args are kept.
			var settler = sl._actor_id(sender)
			if settler == "":
				sl._refuse_unhandshaked(sender, "settlement_intent")
				return
			var raw_args: Variant = payload.get("args", {})
			var clean := {}
			if raw_args is Dictionary:
				for k: Variant in (raw_args as Dictionary).keys():
					var v: Variant = raw_args[k]
					if (v is String or v is int or v is float) and clean.size() < 8:
						clean[str(k).left(16)] = str(v).left(64) if v is String else v
			GameBus.settlement_intent.emit(str(payload.get("action", "")).left(16), clean, settler)
		"clan_intent":
			# Phase 204 — who acts is the connection's player, as for settlements. Only short scalar args are kept.
			var member = sl._actor_id(sender)
			if member == "":
				sl._refuse_unhandshaked(sender, "clan_intent")
				return
			var clan_args: Variant = payload.get("args", {})
			var kept := {}
			if clan_args is Dictionary:
				for k: Variant in (clan_args as Dictionary).keys():
					var v: Variant = clan_args[k]
					if v is String and kept.size() < 4:
						kept[str(k).left(16)] = str(v).left(64)
			GameBus.clan_intent.emit(str(payload.get("action", "")).left(16), kept, member)
		"chest_intent":
			# Phase 208 — who acts is the connection's player; which chest or door comes from the host's own view of
			# where that player stands. Only short scalar args are kept, and ChestSlice checks each one.
			var opener = sl._actor_id(sender)
			if opener == "":
				sl._refuse_unhandshaked(sender, "chest_intent")
				return
			var chest_args: Variant = payload.get("args", {})
			var held := {}
			if chest_args is Dictionary:
				for k: Variant in (chest_args as Dictionary).keys():
					var v: Variant = chest_args[k]
					if (v is String or v is int or v is float) and held.size() < 6:
						held[str(k).left(16)] = str(v).left(64) if v is String else v
			GameBus.chest_intent.emit(str(payload.get("action", "")).left(16), held, opener)
		"fish_intent":
			# Phase 322 — who casts is the connection's player; only the two offsets are kept, FishingSlice checks them.
			var angler = sl._actor_id(sender)
			if angler == "":
				sl._refuse_unhandshaked(sender, "fish_intent")
				return
			var fish_args: Variant = payload.get("args", {})
			var kept_fish := {}
			if fish_args is Dictionary:
				for k: String in ["dx", "dz"]:
					var v: Variant = (fish_args as Dictionary).get(k, null)
					if v is float or v is int:
						kept_fish[k] = v
			GameBus.fish_intent.emit(str(payload.get("action", "")).left(16), kept_fish, angler)
		"station_intent":
			# Phase 268 — who places or picks up is the connection's player; only short scalar args are kept, and
			# StationWiring checks each one (the item against the pack, the offset against reach, the owner).
			var placer = sl._actor_id(sender)
			if placer == "":
				sl._refuse_unhandshaked(sender, "station_intent")
				return
			var st_args: Variant = payload.get("args", {})
			var kept_st := {}
			if st_args is Dictionary:
				for k: Variant in (st_args as Dictionary).keys():
					var v: Variant = st_args[k]
					if (v is String or v is int or v is float) and kept_st.size() < 6:
						kept_st[str(k).left(16)] = str(v).left(64) if v is String else v
			GameBus.station_intent.emit(str(payload.get("action", "")).left(16), kept_st, placer)
		"vehicle_intent":
			# Phase 234 — who places, boards or leaves is the connection's player; the host binds the id and
			# VehicleSlice checks each intent. A client never sends a vehicle position (no branch for one).
			var rider = sl._actor_id(sender)
			if rider == "":
				sl._refuse_unhandshaked(sender, "vehicle_intent")
				return
			var vh_args: Variant = payload.get("args", {})
			var kept_vh := {}
			if vh_args is Dictionary:
				for k: Variant in (vh_args as Dictionary).keys():
					var v: Variant = vh_args[k]
					if (v is String or v is int or v is float) and kept_vh.size() < 6:
						kept_vh[str(k).left(16)] = str(v).left(64) if v is String else v
			GameBus.vehicle_intent.emit(str(payload.get("action", "")).left(16), kept_vh, rider)
		"writing_intent":
			# Phase 209 — who writes or reads is the connection's player, never a name in the payload; the item
			# is a short string WritingSlice checks against the fabric's writing items and that player's pack.
			var writer = sl._actor_id(sender)
			if writer == "":
				sl._refuse_unhandshaked(sender, "writing_intent")
				return
			var w_item: Variant = payload.get("item_id", "")
			GameBus.writing_intent.emit(str(payload.get("action", "")).left(16), str(w_item).left(64) if w_item is String else "", writer)
		"barber_intent":   # Phase 236 (net_barber.gd)
			preload("res://src/networking/net_barber.gd").route(sl, sender, payload)
		"tame_intent":
			# Phase 35 — and the same for taming: the flag and the companion bind
			# to the connection's own player, never to a name in the payload.
			# Phase 47 — the payload's bare-hands claim is NOT read: the host evaluates
			# the fabric's rule against its own copy of the sender's worn set (PlayerRegistry.get_equipment).
			var tamer = sl._actor_id(sender)
			if tamer == "":
				sl._refuse_unhandshaked(sender, "tame_intent")
				return
			GameBus.tame_intent.emit(str(payload.get("instance_id", "")), tamer)
		"pickup_intent", "drop_intent":
			# The taker or dropper is the connection's player; LootWiring checks reach, the pickup and the bag.
			var looter = sl._actor_id(sender)
			if looter == "":
				sl._refuse_unhandshaked(sender, str(payload["type"]))
				return
			var l_id: Variant = payload.get("id", "")
			if not l_id is String:
				return
			if str(payload["type"]) == "pickup_intent":
				GameBus.pickup_intent.emit((l_id as String).left(64), looter)
			else:
				var l_qty: Variant = payload.get("qty", 0)
				if l_qty is int or l_qty is float:
					# The offset from the body is optional (absent: at the feet); LootWiring clamps its length.
					GameBus.drop_intent.emit((l_id as String).left(64), clampi(int(l_qty), 0, 1000000),
						_finite_vec3(payload.get("off", null)), looter)
		"attack_intent":
			# The attacker is the connection's player, never a name in the payload; CombatWiring checks the
			# target, the reach (host's own record of the sender) and the swing rate.
			var striker = sl._actor_id(sender)
			if striker == "":
				sl._refuse_unhandshaked(sender, "attack_intent")
				return
			var a_iid: Variant = payload.get("instance_id", "")
			if a_iid is String:
				GameBus.attack_intent.emit((a_iid as String).left(64), striker)
		"aim_target":
			# Phase 321 — the aimer is the connection's player; CombatWiring checks the target, the reach and the rate.
			var aimer = sl._actor_id(sender)
			if aimer == "":
				sl._refuse_unhandshaked(sender, "aim_target")
				return
			var aim_iid: Variant = payload.get("instance_id", "")
			if aim_iid is String and (aim_iid as String) != "":
				GameBus.aim_target_intent.emit((aim_iid as String).left(64), aimer)
		"ability_intent":
			# Phase 229 — the user is the connection's player; CombatWiring checks the ability's tiers against the
			# host's own record of that player's skill and weapon, then the target, reach and swing rate.
			var user = sl._actor_id(sender)
			if user == "":
				sl._refuse_unhandshaked(sender, "ability_intent")
				return
			var ab: Variant = payload.get("ability", "")
			var ab_iid: Variant = payload.get("instance_id", "")
			if ab is String and ab_iid is String:
				GameBus.ability_intent.emit((ab as String).left(64), (ab_iid as String).left(64), user)
		"mount_intent":
			# Phase 216 — the rider is the connection's player; the creature must be that player's own companion.
			var rider = sl._actor_id(sender)
			if rider == "":
				sl._refuse_unhandshaked(sender, "mount_intent")
				return
			GameBus.mount_intent.emit(str(payload.get("instance_id", "")).left(64), rider)
		"dismount_intent":
			var dismounter = sl._actor_id(sender)
			if dismounter == "":
				sl._refuse_unhandshaked(sender, "dismount_intent")
				return
			GameBus.dismount_intent.emit(dismounter)
		"chat_intent":
			# Phase 85 — a chat line or command is said BY the connection's player; the host's
			# ChatSlice decides whether a command is theirs to run.
			var speaker = sl._actor_id(sender)
			if speaker == "":
				sl._refuse_unhandshaked(sender, "chat_intent")
				return
			var said: Variant = payload.get("text", "")
			if said is String:
				GameBus.chat_intent.emit(said, speaker)
		"gesture_intent":
			# Phase 159 — a gesture is started or ended for the connection's own player, never for a name
			# in the payload; the host's GestureSlice validates the id, the player's state and the rate.
			var actor = sl._actor_id(sender)
			if actor == "":
				sl._refuse_unhandshaked(sender, "gesture_intent")
				return
			var wanted: Variant = payload.get("g", "")
			if wanted is String and (wanted as String).length() <= sl.GESTURE_ID_MAX:
				GameBus.gesture_intent.emit(wanted, actor)
		"held_intent":
			# Phase 280 — the held item is for the connection's own player, never a name in the payload; the
			# host's wiring checks the id, the pack and the rate.
			var holder = sl._actor_id(sender)
			if holder == "":
				sl._refuse_unhandshaked(sender, "held_intent")
				return
			var held_id: Variant = payload.get("i", "")
			if held_id is String and (held_id as String).length() <= HeldItem.MAX_ID_CHARS:
				GameBus.held_item_intent.emit(held_id, holder)
		"creation_intent":
			# Phase 181 — a creation or skip is for the connection's own player, never a name in the payload; the
			# registry validates every field, the name's uniqueness and the rate.
			var creator = sl._actor_id(sender)
			if creator == "":
				sl._refuse_unhandshaked(sender, "creation_intent")
				return
			var action := str(payload.get("action", ""))
			if action == "create" or action == "skip":
				GameBus.character_creation_intent.emit(action, sl.CreationRules.intent_fields(payload), creator)
		"title_intent":
			# Phase 273 — a title is worn BY the connection's own player; the host refuses one not unlocked.
			var wearer = sl._actor_id(sender)
			if wearer == "":
				sl._refuse_unhandshaked(sender, "title_intent")
				return
			var wanted_title: Variant = payload.get("title", "")
			if wanted_title is String and (wanted_title as String).length() <= 40:
				GameBus.title_choose_intent.emit(wanted_title, wearer)
		"look_request":
			# Phase 181 — a bound client asks for one peer's look; answered only inside its AOI.
			if sl._actor_id(sender) == "":
				sl._refuse_unhandshaked(sender, "look_request")
				return
			var subject: Variant = payload.get("peer_id", 0)
			if subject is int or subject is float:
				sl.answer_look_request(sender, int(subject))
		"harvest_intent", "carry_intent":
			# Phase 161 — a carcass action is done BY the connection's player; the host re-checks range,
			# tool, capacity and state in the carcass wiring (a client's claim is never read).
			var worker = sl._actor_id(sender)
			if worker == "":
				sl._refuse_unhandshaked(sender, str(payload.get("type", "")))
				return
			var cid: Variant = payload.get("id", "")
			if cid is String and (cid as String).length() <= 32:
				if str(payload.get("type", "")) == "harvest_intent":
					GameBus.harvest_intent.emit(cid, worker)
				else:
					GameBus.carry_intent.emit(cid, worker)
		"carcass_drop_intent":
			var dropper = sl._actor_id(sender)
			if dropper == "":
				sl._refuse_unhandshaked(sender, "carcass_drop_intent")
				return
			GameBus.carcass_drop_intent.emit(dropper)
		"equip_intent":
			# Phase 47 — a worn-slot action is applied to the connection's player, never
			# to a name in the payload; the registry checks it against the fabric and the bag.
			var wearer = sl._actor_id(sender)
			if wearer == "":
				sl._refuse_unhandshaked(sender, "equip_intent")
				return
			var slot: Variant = payload.get("slot", "")
			var item: Variant = payload.get("item", "")
			if slot is String and item is String:
				var seq: Variant = payload.get("seq", 0)
				var seq_n: int = int(seq) if (seq is int or seq is float) else 0
				# Phase 119 — an action numbered below one already applied is stale or replayed: ignored.
				if seq_n < sl.player_registry.equip_seq_of(wearer):
					return
				sl.player_registry.note_equip_seq(wearer, seq_n)
				GameBus.equip_intent.emit(wearer, slot, item)
		"block_edit_intent":
			# Phase 36 — a world edit needs a bound identity AND a target within the
			# host's evidence of arm's reach. The block position arrives as a bare
			# claim: with no reach check a client could mine or build anywhere in the
			# world (under another player's feet included), and with no handshake
			# requirement it could do so before the host knew who it was at all.
			#
			# Phase 42 review — the bound identity also RIDES the request now, so the
			# action resolves against that player's own pack: without it the host
			# credited its own inventory with a client's material (and spent its own on
			# a client's placement). `action`/`material` are still the client's claims,
			# but neither grants anything — the actor is the connection, the material
			# must be a real fabric material, and the debit lands on the actor's pack.
			# Phase 263 — the client's prediction number, echoed in the answer: applied (`block_changed` tagged
			# with it) or refused (`block_edit_refused`), whichever way the edit goes below.
			var seq := edit_seq_of(payload)
			if sl._actor_id(sender) == "":
				sl._refuse_unhandshaked(sender, "block_edit_intent")
				_refuse_edit(sender, seq)
				return
			var action := str(payload.get("action", ""))
			if payload.has("pk") and not sl.WorldPos.packet_has_pos(payload):
				sl._warn_malformed_position(sender)
				_refuse_edit(sender, seq)
				return
			var ipos = sl.WorldPos.packet_world(payload, sl._vec3(payload.get("position", [])))
			var iexact = sl.WorldPos.pos_from_packet(payload) if payload.has("pk") else {}
			var inorm = sl._vec3(payload.get("normal", [0, 1, 0]))
			if not sl._within_reach(sender, ipos, sl.MAX_EDIT_REACH):
				ClientInput.warn("edit_reach", "NetworkingSlice: block_edit_intent from peer %d is out of reach — dropped" % sender)
				_refuse_edit(sender, seq)
				return
			_edit_ack = { "peer": sender, "seq": seq, "action": action }
			if action == "mine":
				# Phase 259 — a mine is the completion of timed work the host started and timed itself.
				if _work_claimed(sender, "block", "", ipos, inorm, iexact):
					GameBus.block_mine_requested.emit(ipos, inorm, sl._actor_id(sender), iexact)
			elif action == "place":
				GameBus.block_place_requested.emit(
					ipos, inorm, sl._actor_id(sender), str(payload.get("material", "")), iexact)
			elif GroundShaping.OPS.has(action):
				# Phase 301 — fill / flatten / smooth: the completion of a hold the host timed for that op; the host
				# plans the op from its own tool, skill and runs (a tool without the op plans nothing).
				if _work_claimed(sender, action, "", ipos, inorm, iexact):
					GameBus.ground_shape_requested.emit(action, ipos, inorm, sl._actor_id(sender), iexact)
			elif action == RoadRules.OP:
				# Phase 235 — a road tile: the completion of a pave hold the host timed; the host plans it again from
				# its own tool, pack and runs.
				if _work_claimed(sender, action, "", ipos, inorm, iexact):
					GameBus.ground_shape_requested.emit(action, ipos, inorm, sl._actor_id(sender), iexact)
			else:
				ClientInput.warn("edit_action", "NetworkingSlice: unknown block_edit_intent action '%s' from peer %d" % [ClientInput.clip(action), sender])
			# Nothing applied it (the edit's `block_changed` clears the mark): the prediction is refused (Phase 325: with
			# the completion check's reason, logged).
			if not _edit_ack.is_empty():
				var why := str(_edit_ack.get("reason", "refused"))
				_edit_ack = {}
				_log_refusal(sender, seq, action, why, ipos, inorm, iexact)
				_refuse_edit(sender, seq, why)
		"tree_chop_intent":
			# Phase 36 — same two rules as block_edit_intent. The intent names only
			# a tree id, so the reach check resolves the tree's own position through
			# the wired TreeSlice (a tree the host does not have is not chopable
			# either — TreeSlice re-checks that too, authoritatively). The host then
			# re-runs the chop and broadcasts tree_chopped back to every client.
			#
			# Phase 42 review — and the bound identity rides the request, so the wood
			# and the axe's wear are the CHOPPER's (see the block_edit_intent arm).
			if sl._actor_id(sender) == "":
				sl._refuse_unhandshaked(sender, "tree_chop_intent")
				return
			var tree_id := str(payload.get("tree_id", ""))
			if not sl._chop_is_in_reach(sender, tree_id):
				ClientInput.warn("chop_reach", "NetworkingSlice: tree_chop_intent from peer %d is out of reach — dropped" % sender)
				return
			if not _work_claimed(sender, "tree", tree_id, Vector3.ZERO, Vector3.UP, {}):
				return
			GameBus.tree_chop_requested.emit(tree_id, sl._actor_id(sender))
		"loose_pick_intent":
			# Phase 261 — LooseItemSlice answers: it checks the item exists, the sender's reach, and binds the actor.
			GameBus.loose_pick_intent.emit(sender, str(payload.get("id", "")))
		"work_start_intent", "work_cancel_intent":
			_work_intent(sender, payload)
		"market_list_intent":
			# Phase 36 — a listing is the CONNECTION's player selling. `seller` used
			# to be passed through verbatim unless it read exactly "player", so a
			# client could name a victim: the escrow debit then emptied that player's
			# inventory into a listing the attacker could buy back.
			var seller = sl._actor_id(sender)
			if seller == "":
				sl._refuse_unhandshaked(sender, "market_list_intent")
				return
			GameBus.market_list_intent.emit(
				seller,
				str(payload.get("item_id", "")),
				int(payload.get("quantity", 0)),
				float(payload.get("price", 0.0))
			)
		"market_buy_intent":
			# Phase 36 — the buyer is the connection's player too: naming one let a
			# client drain a victim's market purchases into its own listing.
			var buyer = sl._actor_id(sender)
			if buyer == "":
				sl._refuse_unhandshaked(sender, "market_buy_intent")
				return
			GameBus.market_buy_intent.emit(str(payload.get("listing_id", "")), buyer)
		"proposal_submit_intent":
			# Phase 36 — the author is the connection's player, never a name.
			var author = sl._actor_id(sender)
			if author == "":
				sl._refuse_unhandshaked(sender, "proposal_submit_intent")
				return
			GameBus.proposal_submit_intent.emit(
				author,
				str(payload.get("title", "")),
				str(payload.get("body", ""))
			)
		"proposal_vote_intent":
			# Phase 36 — "one vote per distinct voter" is what a quorum MEANS, so the
			# voter must be the connection's player: a client that could name voters
			# could ratify any proposal alone, and could vote a proposal through under
			# the author's name (the one identity the rule forbids).
			var voter = sl._actor_id(sender)
			if voter == "":
				sl._refuse_unhandshaked(sender, "proposal_vote_intent")
				return
			GameBus.proposal_vote_intent.emit(
				str(payload.get("proposal_id", "")),
				voter,
				str(payload.get("verdict", ""))
			)
		"proposal_supersede_intent":
			# Superseding names no party — it is a transition between two proposals —
			# so there is no identity to bind. It still requires a bound identity: an
			# anonymous connection may not move the decisions log. WHICH players may
			# supersede a given proposal is a governance rule, not an identity one,
			# and is not decided here.
			if sl._actor_id(sender) == "":
				sl._refuse_unhandshaked(sender, "proposal_supersede_intent")
				return
			GameBus.proposal_supersede_intent.emit(
				str(payload.get("proposal_id", "")),
				str(payload.get("replacement_id", ""))
			)
		"trade_start_intent":
			# Phase 36 — party_a is the connection's player: a client cannot open a
			# session in someone else's name. party_b is the counterparty the client
			# NAMES — an invite is the one thing a payload may legitimately name here,
			# because it grants nothing: every later step (propose, accept, reject)
			# acts as the connection's own player, so a session aimed at a name nobody
			# answers simply never resolves. Rate-limited like every other intent, so
			# a nameless invite flood cannot be a cheap amplification either.
			var actor = sl._actor_id(sender)
			if actor == "":
				sl._refuse_unhandshaked(sender, "trade_start_intent")
				return
			var raw_other := str(payload.get("party_b", ""))
			# Phase 331: a client cannot know another player's id; "@nearest" asks the host to pick the closest one.
			var other = raw_other if (raw_other == "@nearest" or (raw_other.begins_with("@peer:") and raw_other.substr(6).is_valid_int())) else sl._named_party(raw_other)   # Phase 330: "@peer:<id>" is the player menu's target
			if other == "" or other == actor:
				ClientInput.warn("trade_party", "NetworkingSlice: trade_start_intent from peer %d names an unusable counterparty — dropped" % sender)
				return
			GameBus.trade_start_intent.emit(actor, other)
		"trade_propose_intent":
			# Phase 36 — the party proposing is the connection's player.
			var proposer = sl._actor_id(sender)
			if proposer == "":
				sl._refuse_unhandshaked(sender, "trade_propose_intent")
				return
			GameBus.trade_propose_intent.emit(
				str(payload.get("trade_id", "")),
				proposer,
				payload.get("give", {}),
				payload.get("want", {})
			)
		"trade_accept_intent":
			# Phase 36 — THE trade finding: `party` used to pass through verbatim,
			# so a client could accept AS the other side and commit the other
			# player's goods. The accepter is the connection's player, always.
			var accepter = sl._actor_id(sender)
			if accepter == "":
				sl._refuse_unhandshaked(sender, "trade_accept_intent")
				return
			GameBus.trade_accept_intent.emit(
				str(payload.get("trade_id", "")),
				accepter
			)
		"trade_reject_intent":
			# Phase 36 — and a client may only reject on its own behalf (a spoofed
			# reject closed another player's session for both sides).
			var rejecter = sl._actor_id(sender)
			if rejecter == "":
				sl._refuse_unhandshaked(sender, "trade_reject_intent")
				return
			GameBus.trade_reject_intent.emit(
				str(payload.get("trade_id", "")),
				rejecter
			)
		"friend_request_intent":
			# Phase 330 — the requester is the connection's own player; the target is a peer token the host resolves
			# and range-checks (`FriendSlice.request`), so a client cannot name anyone else's id or reach.
			var asker = sl._actor_id(sender)
			if asker == "":
				sl._refuse_unhandshaked(sender, "friend_request_intent")
				return
			var target := str(payload.get("to", "")).left(24)
			if target.begins_with("@peer:") and target.substr(6).is_valid_int():
				GameBus.friend_request_intent.emit(asker, target)
		"friend_answer_intent":
			var answerer = sl._actor_id(sender)
			if answerer == "":
				sl._refuse_unhandshaked(sender, "friend_answer_intent")
				return
			GameBus.friend_answer_intent.emit(str(payload.get("request_id", "")).left(32), answerer, bool(payload.get("accept", false)))
		"friend_remove_intent", "friends_list_intent":
			# Phase 336 — the owner is the connection's own player; the friend is named by public handle and must be a
			# current friend (`FriendSlice.remove`, which also rate-limits both intents).
			var owner = sl._actor_id(sender)
			if owner == "":
				sl._refuse_unhandshaked(sender, str(payload.get("type", "")))
				return
			if str(payload.get("type", "")) == "friends_list_intent":
				GameBus.friends_list_intent.emit(owner)
			else:
				GameBus.friend_remove_intent.emit(owner, str(payload.get("handle", "")).left(24))
		_:
			# Clients may not send host-authoritative types (block_changed,
			# inventory_synced, etc.) — drop anything else and log it.
			ClientInput.warn("type", "NetworkingSlice: unexpected type '%s' from client %d — dropped" % [ClientInput.clip(ptype), sender])

## Drain the emulator queue, delivering due packets via the real RPC.
func _drain_emulator(now_ms: float = -1.0) -> void:
	var now := now_ms if now_ms >= 0.0 else float(Time.get_ticks_msec())
	var i := 0
	while i < sl._pending.size():
		var entry: Dictionary = sl._pending[i]
		if float(entry["at_ms"]) <= now:
			var msg: Variant = JSON.parse_string(str(entry["payload"]))
			# Phase 135 — a packet whose connection is gone (or never completed) is lost with it, as on
			# a real wire; sending it would raise an RPC error per packet on every frame.
			if msg is Dictionary and sl._peer_reachable(int(entry["peer_id"])):
				sl._ensure_transport().send(int(entry["peer_id"]), msg)
			else:
				sl.emulator_dropped += 1
				if sl._role == sl.Role.HOST:
					sl._link_free_at_ms.erase(int(entry["peer_id"]))
					sl._ordered_at_ms.erase(int(entry["peer_id"]))
			sl._pending.remove_at(i)
		else:
			i += 1

## Phase 162 — drop the per-peer receive channels (`"<peer>:<type>"` seq frontiers, dedup windows, gap
## warning clocks) and the emulated link of a peer that left. They were kept for every peer that ever
## connected: the crowd stress run's `churn` pattern counts them as orphans.
func forget_peer_channels(id: int) -> void:
	var prefix := "%d:" % id
	for table: Dictionary in [sl._recv_seq, sl._recv_seen, sl._seq_gap_warn_ms]:
		for key in table.keys():
			if str(key).begins_with(prefix):
				table.erase(key)
	sl._link_free_at_ms.erase(id)
	sl._ordered_at_ms.erase(id)

## Phases 140 and 204 — a client forwards a settlement or clan intent; the host binds the identity and validates the rest.
func forward_intent(type: String, action: String, args: Dictionary) -> void:
	if sl._role != sl.Role.CLIENT:
		return
	sl._broadcast({ "type": type, "action": action, "args": args })

func forward_clan_intent(action: String, args: Dictionary, _player_id: String) -> void:
	forward_intent("clan_intent", action, args)

## A wire `[x, y, z]` of finite numbers as a Vector3; anything else is ZERO.
static func _finite_vec3(v: Variant) -> Vector3:
	if not v is Array or (v as Array).size() != 3:
		return Vector3.ZERO
	for c in v:
		if not (c is int or c is float) or not is_finite(float(c)):
			return Vector3.ZERO
	return Vector3(float(v[0]), float(v[1]), float(v[2]))

## Client → host: a melee swing at a creature. Like tame_intent it names only the target; the host binds the
## attacker to the connection and checks reach against its own record of where that player is.
func forward_attack_intent(instance_id: String, _player_id: String) -> void:
	if sl._role != sl.Role.CLIENT:
		return
	sl._broadcast({ "type": "attack_intent", "instance_id": instance_id })

## Phase 229 — client → host: a combat ability at a creature. It names the ability and the target only; the host
## binds the user to the connection and reads the skill and weapon tiers from its own records.
func forward_ability_intent(ability: String, instance_id: String, player_id: String) -> void:
	if sl._role != sl.Role.CLIENT or player_id != "":
		return
	sl._broadcast({ "type": "ability_intent", "ability": ability, "instance_id": instance_id })

func forward_chest_intent(action: String, args: Dictionary, _player_id: String) -> void:
	forward_intent("chest_intent", action, args)

## Phase 322 — a client forwards a cast; the host binds the identity and FishingSlice checks the rest.
func forward_fish_intent(action: String, args: Dictionary, _player_id: String) -> void:
	forward_intent("fish_intent", action, args)

## Phase 209 — a client forwards a writing intent; the host binds the identity.
func forward_writing_intent(action: String, item_id: String, _player_id: String) -> void:
	if sl._role != sl.Role.CLIENT:
		return
	sl._broadcast({ "type": "writing_intent", "action": action, "item_id": item_id })

func forward_barber_intent(kind: String, value: Variant, _player_id: String) -> void:   # Phase 236
	preload("res://src/networking/net_barber.gd").forward(sl, kind, value)

# ---------------------------------------------------------------------------
# Phase 259 — timed work. The host starts a session with the duration it computed itself and accepts the
# chop / mine only once that time has passed. Without a WorkHost a remote chop / mine is refused.
# ---------------------------------------------------------------------------

func _work_host() -> Variant:
	return sl.get_meta("work_host") if sl.has_meta("work_host") else null

## A completion claim: true only when the sender's own session on this target has run out. No WorkHost wired
## refuses (fails closed); `WorkHost.enforce = false` is a test-only switch.
func _work_claimed(sender: int, kind: String, tree_id: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> bool:
	var host: Variant = _work_host()
	if host == null:
		return false
	if not host.enforce:
		return true
	var actor: String = sl._actor_id(sender)
	var t: Dictionary = host.resolve(actor, kind, tree_id, pos, normal, exact)
	var session: Dictionary = host.sessions.session(actor)
	if t.is_empty() or not host.claim(actor, str(t["key"]), Time.get_ticks_msec() * 0.001, true, str(t.get("plan", "")),
			str(t.get("stamp", ""))):
		if not _edit_ack.is_empty():
			_edit_ack["reason"] = host.claim_refusal(session, t, kind)   # Phase 325: `claimed`, `changed` or `refused`
		ClientInput.warn("completion", "NetworkingSlice: %s completion from peer %d refused (start check '%s') — dropped" % [kind, sender, str(host.last_refusal)])
		return false
	GameBus.work_anim_changed.emit(sender, "")
	return true

func _work_intent(sender: int, payload: Dictionary) -> void:
	var host: Variant = _work_host()
	var actor: String = sl._actor_id(sender)
	if host == null or actor == "":
		return
	if str(payload.get("type", "")) == "work_cancel_intent":
		host.cancel(actor)
		GameBus.work_anim_changed.emit(sender, "")
		return
	var kind := str(payload.get("work", ""))
	var tree_id := str(payload.get("tree_id", ""))
	var pos := Vector3.ZERO
	var exact := {}
	if kind == "tree":
		if not sl._chop_is_in_reach(sender, tree_id):
			return
	elif kind == "block" or GroundShaping.OPS.has(kind) or kind == RoadRules.OP:
		if payload.has("pk") and not sl.WorldPos.packet_has_pos(payload):
			sl._warn_malformed_position(sender)
			return
		pos = sl.WorldPos.packet_world(payload, sl._vec3(payload.get("position", [])))
		exact = sl.WorldPos.pos_from_packet(payload) if payload.has("pk") else {}
		if not sl._within_reach(sender, pos, sl.MAX_EDIT_REACH):
			_refuse_work(sender, kind, "out_of_reach", pos, sl._vec3(payload.get("normal", [0, 1, 0])), exact)
			return
	else:
		return
	var r: Dictionary = host.start(actor, kind, tree_id, pos, sl._vec3(payload.get("normal", [0, 1, 0])), exact, Time.get_ticks_msec() * 0.001)
	if bool(r["ok"]):
		GameBus.work_anim_changed.emit(sender, str(r["action"]))   # Phase 281: the host's copy, then peers in range
		sl._deliver(sender, { "type": "work_started", "key": r["key"], "duration": float(r["duration"]) * (1.0 - host.sessions.resumed(actor)), "action": r["action"], "material": r["material"] })
	else:
		_refuse_work(sender, kind, str(r.get("reason", "")), pos, sl._vec3(payload.get("normal", [0, 1, 0])), exact, tree_id)

## Phase 325 — a dig that cannot be done is refused at its start, with its reason (`WorkRefusal`): no bar fills.
func _refuse_work(sender: int, kind: String, reason: String, pos: Vector3, normal: Vector3, exact: Dictionary, tree_id: String = "") -> void:
	if kind == "block":
		sl._deliver(sender, WorkRefusal.packet(reason, pos, normal, exact))
	elif kind == "tree" and reason != "":
		sl._deliver(sender, WorkRefusal.packet(reason, pos, normal, exact, tree_id))

## Phase 325 — a refused mine's log line (`WorkHost.log_refusal`): the edit number, actor, reason and the tile.
func _log_refusal(sender: int, seq: int, action: String, why: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> void:
	if action == "mine" and _work_host() != null:
		_work_host().log_refusal(seq, sl._actor_id(sender), why, pos, normal, exact)

# --- Phase 263: answers to a client's predicted edit ---

## The edit a client's intent is being resolved for (`{ peer, seq, action }`), set only while the intent's
## request runs: the `block_changed` that request emits is that edit's confirmation.
var _edit_ack: Dictionary = {}
## How many predicted edits this host refused (the net harness reads it).
var edit_refusals_sent := 0

## The prediction number an intent carries: a positive int below 2^31, else 0 (nothing to answer). It is echoed
## back and grants nothing.
static func edit_seq_of(payload: Dictionary) -> int:
	var v: Variant = payload.get("edit_seq", 0)
	if not (v is int or v is float) or not is_finite(float(v)):
		return 0
	var n := int(v)
	return n if n > 0 and n < (1 << 31) and float(n) == float(v) else 0

## Phase 325 — `reason`: `EditPrediction.ROLLBACK_REASONS` (`changed` / `claimed` from the completion, else `refused`).
func _refuse_edit(peer: int, seq: int, reason: String = "refused") -> void:
	if seq <= 0:
		return
	edit_refusals_sent += 1
	sl._deliver(peer, { "type": "block_edit_refused", "edit_seq": seq, "reason": reason })


## PR #648 review — host: the span the edit an intent asked for changed, `[tile x, tile z, bottom, top]`.
func on_block_edit_span(tile: Vector2i, bottom: float, top: float) -> void:
	if not _edit_ack.is_empty():
		_edit_ack["span"] = [tile.x, tile.y, bottom, top]

## The span a tagged `block_changed` carries, as `{ tile, bottom, top }`; `{}` when it is missing or malformed.
static func edit_span_of(payload: Dictionary) -> Dictionary:
	var v: Variant = payload.get("edit_span")
	if not (v is Array) or (v as Array).size() != 4:
		return {}
	for x in v:
		if not (x is int or x is float) or not is_finite(float(x)) or absf(float(x)) > 1.0e15:
			return {}
	if float(v[0]) != floorf(float(v[0])) or float(v[1]) != floorf(float(v[1])) or float(v[3]) < float(v[2]):
		return {}
	return { "tile": Vector2i(int(v[0]), int(v[1])), "bottom": float(v[2]), "top": float(v[3]) }

## Host: an applied edit goes to the peers in range. The one a client's intent asked for carries its prediction
## number and the asker's peer id, so that client keeps its prediction instead of applying the edit twice.
func on_block_changed(action: String, position: Vector3, normal: Vector3, material: String) -> void:
	if sl._role != sl.Role.HOST:
		return
	var packet := {
		"type":     "block_changed",
		"action":   action,
		"position": sl.WorldPos.to_wire(position),
		"normal":   [normal.x, normal.y, normal.z],
		"material": material,
	}
	# Phase 300 — a mine intent the host answered with a brush op ("dig") is still that intent's confirmation.
	if not _edit_ack.is_empty() and (str(_edit_ack["action"]) == action or (action == "dig" and str(_edit_ack["action"]) == "mine") \
			or (action == "shape" and GroundShaping.OPS.has(str(_edit_ack["action"])))):
		if int(_edit_ack["seq"]) > 0:
			packet["edit_seq"] = int(_edit_ack["seq"])
			packet["by"] = int(_edit_ack["peer"])
			if _edit_ack.has("span"):
				packet["edit_span"] = _edit_ack["span"]   # PR #648 review: what the host resolved, to compare with the prediction
		_edit_ack = {}
	sl._broadcast_aoi(packet, position)

## Phase 19 — sequence dedup / gap detection.
## Uses a per-type sliding window so reordered-but-unseen packets are accepted
## (returned true) rather than silently dropped. Only true duplicates (the same
## seq already in the seen window) and packets older than DEDUP_WINDOW behind
## the frontier are dropped (returned false).
## Gap warnings are rate-limited to one per second per (peer, type) channel.
func _dedup(sender: int, payload: Dictionary) -> bool:
	if not ClientInput.is_number(payload.get("seq", null)):
		return true   # legacy packet without seq — accept (one that is no number is refused by the router)
	var seq: int = int(payload["seq"])
	var ptype: String = str(payload.get("type", "_"))
	var key: String = "%d:%s" % [sender, ptype]

	if not sl._recv_seen.has(key):
		# Phase 397 — the type is the sender's own text and a channel lives until it disconnects: both are bounded.
		if ptype.length() > MAX_TYPE_CHARS or _channel_count(sender) >= MAX_PEER_CHANNELS:
			ClientInput.warn("channel", "NetworkingSlice: peer %d opens too many or too long packet types — dropped" % sender)
			return false
		sl._recv_seen[key] = {}
	var seen: Dictionary = sl._recv_seen[key]

	# True duplicate: this exact seq was already accepted in the window.
	if seen.has(seq):
		return false

	var last: int = sl._recv_seq.get(key, -1)

	# Phase 256 — a binary layout carries `seq` as a u16: a counter far behind the frontier has wrapped, so
	# the channel starts a new lap rather than refusing every packet until the sender catches up.
	if last >= 0 and sl.PacketCodec.has_layout(ptype) and last - seq > sl.PacketCodec.SEQ_MOD / 2:
		seen.clear()
		last = -1

	# Too stale: more than DEDUP_WINDOW behind the frontier — cannot reorder.
	if last >= 0 and seq < last - sl.DEDUP_WINDOW:
		return false

	# Forward gap (packet loss): log at most once per second per channel.
	if last >= 0 and seq > last + 1:
		var now_ms: float = float(Time.get_ticks_msec())
		var gap_last: float = float(sl._seq_gap_warn_ms.get(key, -sl.SEQ_GAP_WARN_INTERVAL_MS))
		if now_ms - gap_last >= sl.SEQ_GAP_WARN_INTERVAL_MS:
			ClientInput.warn("seq_gap", "NetworkingSlice: seq gap — peer %d type '%s' frontier %d got %d" % [sender, ClientInput.clip(ptype), last, seq])
			sl._seq_gap_warn_ms[key] = now_ms

	# Mark seen and prune entries beyond the window.
	seen[seq] = true
	var cutoff: int = seq - sl.DEDUP_WINDOW
	for k: int in seen.keys():
		if k < cutoff:
			seen.erase(k)

	# Advance the frontier only when this seq is higher.
	if seq > last:
		sl._recv_seq[key] = seq

	return true

const MAX_TYPE_CHARS := 48
const MAX_PEER_CHANNELS := 256

func _channel_count(sender: int) -> int:
	var prefix := "%d:" % sender
	var n := 0
	for key: String in sl._recv_seen:
		if key.begins_with(prefix):
			n += 1
	return n

## Resolve the counterparty a client NAMED on a trade invite to the player id it
## denotes, or "" when it denotes nothing this host can open a session with.
##
## Phase 36 — this is the ONE identity a client payload may legitimately name: an
## invite grants the named player nothing (it is answered by that player's own
## accept, which is bound to its own connection), and every ACTING half is bound to
## the sender. Requiring the name to resolve against the registry means the host
## only ever opens a session with a player it knows and that is online right now —
## an invite to an offline or invented id is dropped, not parked.
##
## Phase 37 — the name must be a public HANDLE (see
## PlayerRegistry.resolve_named_party): accepting a raw player id as well turned this
## into a yes/no oracle for "is this exact id online", which is a probing tool, not a
## feature. An id is a bearer token and a client is never told one.
func _named_party(raw: String) -> String:
	if raw == "" or sl.player_registry == null:
		return ""
	if not sl.player_registry.has_method("resolve_named_party"):
		return ""
	return str(sl.player_registry.resolve_named_party(raw))

## Phase 205 — host → clients in range: a hit left a structure block standing at `fraction` of its durability.
func _on_block_damaged(position: Vector3, fraction: float) -> void:
	if sl._role != sl.Role.HOST:
		return
	sl._broadcast_aoi({ "type": "block_damaged", "position": sl.WorldPos.to_wire(position), "fraction": fraction }, position)

## Phase 36 — is `position` within `reach` metres of the peer's last recorded
## position? The host records that position from the peer's own movement packets
## (see remember_player_state), so it is the host's evidence of where the peer is,
## not the peer's claim.
##
## A peer that has never reported a position has none the host can check against,
## and the edit is refused rather than measured from an assumed origin:
## `has_last_known_state()` is what distinguishes "never reported" from "at the
## origin" (get_last_known_state answers Vector3.ZERO for both).
func _within_reach(sender: int, position: Vector3, reach: float) -> bool:
	if not sl.has_last_known_state(sender):
		return false
	return sl.get_last_known_state(sender).distance_to(position) <= reach
