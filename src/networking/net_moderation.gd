extends RefCounted
## Phase 344 — moderation on the wire, apart from `net_packets.gd` for its line cap. Host: a proven key is checked
## against the ban list before it is bound to anything, and a kicked peer is told why, heard no more and dropped.

const Rules := preload("res://src/admin/moderation_rules.gd")
const DROP_DELAY := 0.5

var sl: Node
## The ban list (`ModerationStore`), handed over by the admin wiring; null checks nothing (a client, a bare test slice).
var store: RefCounted = null
## peer -> true from its kick to its disconnect: nothing it sends is read, a new key handshake included.
var kicked: Dictionary = {}

func _init(slice: Node) -> void:
	sl = slice

## The ban on the key a peer has just proven, or on the account it brings or already has: "banned" or "".
func ban_refusal(fingerprint: String, legacy_id: String) -> String:
	var e := _ban(fingerprint, legacy_id)
	if e.is_empty():
		return ""
	store.learn_key(e, fingerprint)
	return "banned"

func _ban(fingerprint: String, legacy_id: String) -> Dictionary:
	if store == null:
		return {}
	var accounts: Array = [legacy_id] if legacy_id != "" else []
	if sl.player_registry != null and "accounts" in sl.player_registry:
		accounts.append(str(sl.player_registry.roster.account_of_key(fingerprint)))
	return store.find("bans", fingerprint, accounts.filter(func(a: String) -> bool: return a != ""))

## The `key_refused` packet; a ban's carries the seconds left (0 for a permanent one).
func refusal_packet(reason: String, fingerprint: String) -> Dictionary:
	var out := { "type": "key_refused", "reason": reason }
	if reason == "banned":
		out["left_s"] = Rules.left(_ban(fingerprint, ""), store.clock.call())
	return out

## Host: tell `peer` why, stop reading it, and drop it once the message has left.
func kick(peer: int, key: String, args: Array) -> void:
	sl._deliver(peer, { "type": "kicked", "key": key, "args": args })
	kicked[peer] = true
	var transport: MultiplayerPeer = sl._peer
	if not sl.is_inside_tree() or not transport is ENetMultiplayerPeer:
		return
	sl.get_tree().create_timer(DROP_DELAY + sl._m2._emulated_backlog_s(peer)).timeout.connect(func() -> void:
		if is_instance_valid(sl) and is_instance_valid(transport) and sl._peer == transport and kicked.has(peer) \
				and transport.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and transport.get_peer(peer) != null:
			transport.disconnect_peer(peer))

## Client: the message a `key_refused` for a ban shows.
static func banned_message(payload: Dictionary) -> Dictionary:
	var left: Variant = payload.get("left_s", 0.0)
	return Rules.timed("moderation.refused.banned", float(left) if (left is float or left is int) and is_finite(float(left)) else 0.0)
