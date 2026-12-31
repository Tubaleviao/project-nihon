extends RefCounted
## Phase 389 — what one connection may cost the host before it is a player: a deadline to prove its key, a longer one
## to join, and receive channels only for packet types the host reads.

## Seconds a connection has to complete the key handshake. Generous for a slow link: DTLS is already up when it starts.
const HANDSHAKE_SECONDS := 20.0
## Seconds a keyed connection has to enter the world, the character list and creation screen included.
const JOIN_SECONDS := 600.0
const CHECK_INTERVAL_MS := 250
## Keyed connections that have not joined may hold half the slots (never fewer than this many): a fresh key costs
## nothing, so without a cap they could fill the server for JOIN_SECONDS. A small server keeps one slot free of them.
## Past the cap the oldest go from the address holding the most, so one address's crowd does not push out a player
## still creating a character, and only those that have waited this long, so a restart's reconnects are not cut off.
const MIN_UNJOINED := 8
const CROWDED_SECONDS := 60.0
## Past any counter a client reaches, and still exact as a float (JSON numbers are).
const MAX_SEQ := 1 << 53

## The packet types a peer may send before its key is proven.
const PRE_KEY_TYPES := ["key_hello", "key_proof", "join_intent", "roster_intent"]
## Every other type `_route_c2h` reads (the suite compares this list with the router). Any other type gets no channel.
const TYPES := ["bake_request", "player_moved", "craft_intent", "repair_intent", "research_intent",
	"waystone_travel_intent", "bed_place_intent", "settlement_intent", "clan_intent", "chest_intent", "fish_intent", "farm_intent",
	"station_intent", "vehicle_intent", "writing_intent", "barber_intent", "tame_intent", "pickup_intent", "drop_intent",
	"attack_intent", "aim_target", "ability_intent", "mount_intent", "dismount_intent", "chat_intent", "gesture_intent",
	"held_intent", "creation_intent", "title_intent", "look_request", "harvest_intent", "carry_intent",
	"carcass_drop_intent", "equip_intent", "block_edit_intent", "tree_chop_intent", "loose_pick_intent",
	"work_start_intent", "work_cancel_intent", "market_list_intent", "market_buy_intent", "proposal_submit_intent",
	"proposal_vote_intent", "proposal_supersede_intent", "trade_start_intent", "trade_propose_intent",
	"trade_accept_intent", "trade_reject_intent", "friend_request_intent", "friend_answer_intent",
	"friend_remove_intent", "friends_list_intent", "block_intent", "sign_intent", "bow_intent", "use_item_intent"]

## The deadlines in force (the net harness shortens the first).
var handshake_seconds := HANDSHAKE_SECONDS
var join_seconds := JOIN_SECONDS
var unjoined_limit := MIN_UNJOINED
## Connections dropped at a deadline since boot, and join intents ignored because the peer had joined.
var dropped_total: int = 0
var repeat_joins: int = 0

## peer -> msec it connected, until it joins or leaves.
var _waiting: Dictionary = {}
var _next_check_ms: int = 0

func set_slots(max_clients: int) -> void:
	unjoined_limit = mini(maxi(MIN_UNJOINED, max_clients >> 1), maxi(1, max_clients - 1))

func opened(peer: int, now: int = Time.get_ticks_msec()) -> void:
	_waiting[peer] = now

func closed(peer: int) -> void:
	_waiting.erase(peer)

## The host stopped: its connections went without a disconnect signal, and a later session must not chase them.
func clear() -> void:
	_waiting.clear()

## Whether a packet of this type gets a dedup channel: a handshake type always, a known type once the peer is known.
static func tracks(ptype: String, known_peer: bool) -> bool:
	return ptype in PRE_KEY_TYPES or (known_peer and ptype in TYPES)

## Whether a client packet's sequence number is one a channel may keep: a finite number, zero or more (or none at all).
## The dedup window never prunes below a frontier of 0, so counting down from there would grow it without end.
static func seq_ok(payload: Dictionary) -> bool:
	var seq: Variant = payload.get("seq", 0)
	return (seq is int or seq is float) and is_finite(float(seq)) and seq >= 0 and seq < MAX_SEQ

## The connections to drop at `now`: past their deadline, or keyed ones over `unjoined_limit`. `is_keyed`,
## `is_joined` and `address_of` take a peer id (without the last, every peer has its own address); a joined peer
## is no longer watched.
func overdue(now: int, is_keyed: Callable, is_joined: Callable, address_of: Callable = Callable()) -> Array:
	var out: Array = []
	var keyed: Array = []   # keyed and still in time, oldest first (the order they connected in)
	for peer: int in _waiting.keys():
		if is_joined.call(peer):
			_waiting.erase(peer)
			continue
		var has_key: bool = is_keyed.call(peer)
		if now - int(_waiting[peer]) >= int((join_seconds if has_key else handshake_seconds) * 1000.0):
			out.append(peer)
		elif has_key:
			keyed.append(peer)
	if keyed.size() > unjoined_limit:
		out.append_array(_crowded(now, keyed, address_of))
	return out

## Which of `keyed` (oldest first, more than `unjoined_limit`) to drop.
func _crowded(now: int, keyed: Array, address_of: Callable) -> Array:
	var address: Dictionary = {}
	var held: Dictionary = {}
	for peer: int in keyed:
		address[peer] = address_of.call(peer) if address_of.is_valid() else peer
		held[address[peer]] = int(held.get(address[peer], 0)) + 1
	var out: Array = []
	var left := keyed.duplicate()
	while left.size() > unjoined_limit:
		var most: int = held.values().max()
		var victim := 0
		for peer: int in left:
			if int(held[address[peer]]) == most and now - int(_waiting[peer]) >= int(CROWDED_SECONDS * 1000.0):
				victim = peer
				break
		if victim == 0:
			break
		left.erase(victim)
		held[address[victim]] -= 1
		out.append(victim)
	return out

## Host, every frame: drop the connections past their deadline. `sl` is the NetworkingSlice.
func tick(sl: Node) -> void:
	var now := Time.get_ticks_msec()
	if now < _next_check_ms or _waiting.is_empty() or sl._role != sl.Role.HOST or sl._peer == null:
		return
	_next_check_ms = now + CHECK_INTERVAL_MS
	var joined := func(peer: int) -> bool: return sl.get_player_id(peer) != ""
	for peer: int in overdue(now, sl._m2.join_auth.is_keyed, joined, sl._m2._peer_address):
		_waiting.erase(peer)
		dropped_total += 1
		sl.Diag.warn("NetworkingSlice: peer %d did not join in time — dropped" % peer)
		_drop(sl, peer)

## A keyed peer is a player's client: it is told why, and disconnected once that has left. An unkeyed one just goes.
func _drop(sl: Node, peer: int) -> void:
	var host: MultiplayerPeer = sl._peer
	var close := func() -> void:
		if is_instance_valid(sl) and is_instance_valid(host) and sl._peer == host \
				and host.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and host.get_peer(peer) != null:
			host.disconnect_peer(peer)
	if not sl._m2.join_auth.is_keyed(peer) or not sl.is_inside_tree():
		close.call()
		return
	sl._deliver(peer, { "type": "join_dropped" })
	sl.get_tree().create_timer(sl._m2.PROTOCOL_DROP_DELAY + sl._m2._emulated_backlog_s(peer)).timeout.connect(close)
