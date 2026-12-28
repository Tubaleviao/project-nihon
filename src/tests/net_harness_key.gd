## Net harness step for the keyed join (Phase 228), split out of `net_harness.gd` for its line cap. It takes the
## running harness `h` and uses its role, root, waits and report exactly as a step there does. It runs last, when
## the harness client is already off the host (after `dtls_plaintext_refused`).
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const TlsSteps := preload("res://src/tests/net_harness_tls.gd")

const TAG := "key_identity"
const DETAIL := "copied-key-refused-same-record"

## A second connection from the client process that presents the harness client's PUBLIC key with a private seed of
## its own: it answers the host's challenge with a signature that cannot verify. It is the stress bot's slice (the
## shipped client wire without the game's bus wiring), routing only the key handshake.
class KeyForger:
	extends "res://src/tests/stress_bot_slice.gd"
	var refused_reason := ""
	var accepted := false

	func _route_h2c(payload: Dictionary) -> void:
		match str(payload.get("type", "")):
			"server_hello":
				super._route_h2c(payload)   # the shipped certificate pinning: a reconnect, then the hello starts the handshake
			"key_challenge":
				_m3._answer_key_challenge(payload)
			"key_accepted":
				accepted = true
			"key_refused":
				if refused_reason == "":   # the first refusal is the verdict on the forged proof
					refused_reason = str(payload.get("reason", "")).left(32)

## The forger in its own multiplayer branch, laid out as the main tree's slice (`StressBots._make_bot`).
static func _make_forger(h: Node) -> Array:
	var holder := Node.new()
	holder.name = "key_forger"
	h.add_child(holder)
	h.get_tree().set_multiplayer(SceneMultiplayer.new(), holder.get_path())
	var game := Node.new()
	game.name = "Node"
	holder.add_child(game)
	var root := Node.new()
	root.name = "GameRoot"
	game.add_child(root)
	var slice := KeyForger.new()
	slice.name = "networking_slice"
	root.add_child(slice)
	return [holder, slice]

## Host side: remember the refusal count before the client's wait begins. On a slow link the client's forged join can
## land before the host reaches `key_identity`, and a baseline taken there would miss that refusal.
static func mark_baseline(h: Node) -> void:
	if h._role == "host":
		h.set_meta("key_refusals_before", int(h._root._networking._m2.join_auth.refusals_total))

## The steps that need the harness client off the host: `key_identity`, the connection limits (Phase 389), a ban (Phase 344).
func last_steps(h: Node) -> void:
	await key_identity(h)
	var limits: GDScript = load("res://src/tests/net_harness_limits.gd")
	limits.arm(h)
	await limits.new().connection_limits(h)
	await (load("res://src/tests/net_harness_moderation.gd") as GDScript).new().moderation_ban(h)   # Phase 344

## Phase 228 — a second client that copies the harness client's public key but not its private key is refused
## (`badSignature`), and binds nothing; then the harness client rejoins with its key and gets the same record.
func key_identity(h: Node) -> void:
	if h._role == "host":
		var auth: RefCounted = h._root._networking._m2.join_auth
		var before: int = int(h.get_meta("key_refusals_before", auth.refusals_total))
		var joined: Array = []
		var on_joined := func(peer: int, player: String, re: bool) -> void: joined.append([peer, player, re])
		GameBus.player_joined.connect(on_joined)
		var refused: bool = await h._await_until(func(): return auth.refusals_total > before, h._step_timeout() * 3.0)
		var bound_during: int = joined.size()
		# The rejoin is a reconnect to a record the host already holds, by a keyed account (the client checks it is
		# its own account).
		var back: bool = refused and await h._await_until(func():
			return joined.any(func(j: Array) -> bool:
				var acc: String = h._root._registry.accounts.account_of(str(j[1]))
				return bool(j[2]) and h._root._registry.roster.key_of(acc) != ""),
			h._step_timeout() * 3.0)
		GameBus.player_joined.disconnect(on_joined)
		var ok := refused and bound_during == 0 and back
		h._report(TAG, h.verdict(ok, true), DETAIL if ok else "refused%d-boundearly%d-back%d" % [int(refused), bound_during, int(back)])
		return
	# The host is still watching `dtls_plaintext_refused` (no peer may connect in its window): this client knocked for
	# the lead plus the attempt, so it waits out the rest of that window, plus a margin, before dialling.
	var watch_left: float = TlsSteps.PLAIN_WATCH_SECS - TlsSteps.PLAIN_LEAD_SECS - TlsSteps.PLAIN_ATTEMPT_SECS
	await h._await_settle((watch_left + 3.0) * h._time_scale)
	var a := NetAddress.parse(str(h._root._host_address))
	var own: Dictionary = h._root._networking._m3.player_key
	var account := str(h._root._networking.claimed_player_id)
	if not bool(a["ok"]) or own.is_empty() or account == "":
		h._report(TAG, "fail", "no_key-addr%d-key%d-account%d" % [int(bool(a["ok"])), int(not own.is_empty()), int(account != "")])
		return
	# The copy: the same public key and fingerprint, another private seed.
	var made := _make_forger(h)
	var holder: Node = made[0]
	var forger: Node = made[1]
	forger._m3.player_key = { "seed": Ed25519.generate_seed(), "public_key": own["public_key"], "fingerprint": own["fingerprint"],
		"created": true }
	var err: Error = forger.connect_to(str(a["host"]), int(a["port"]))
	var hello_sent := [false]
	var refused: bool = err == OK and await h._await_until(func():
		if not hello_sent[0] and forger._peer != null \
				and forger._peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			hello_sent[0] = true
			forger.request_handshake()   # nothing on the unverified connection; the pinned one's hello sends one key hello
		return forger.refused_reason != "" or forger.accepted, h._step_timeout() * 3.0)
	var reason: String = forger.refused_reason
	var forged_in: bool = forger.accepted
	forger.disconnect_all()
	holder.queue_free()
	# The real client rejoins with its own key.
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0   # the snapshot deadline counts from this join, not from the last one
	var rejoined: bool = h._root._networking.join(str(a["host"]), int(a["port"])) == OK and await h._await_until(func():
		return not h._root._snapshot_pending, h._step_timeout() * 3.0)
	var same: bool = rejoined and str(h._root._networking.claimed_player_id) == account
	h._root._networking.disconnect_all()
	var ok := refused and reason == "badSignature" and not forged_in and same
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "reason_%s-rejoined%d-same%d" % [reason if reason != "" else "none", int(rejoined), int(same)])
