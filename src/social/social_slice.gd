extends Node
## Phase 345 — blocking and letters. A child of `FriendSlice` (`friends.social`): it shares its store, its names and
## handles, and its per-party intent clock. Host-authoritative: the owner of a block or the sender of a letter is the
## connection's own player, the target is a public handle or a peer token the host resolves, and nothing tells a
## blocked player that they are blocked (they hear `social.refused.unavailable`, or what any stranger hears).

const BlockRules := preload("res://src/social/block_rules.gd")
const RequestRules := preload("res://src/social/request_rules.gd")
const TextSanitize := preload("res://src/core/text_sanitize.gd")

## Seconds between two looks for letters waiting for this machine's own character (written while another one played).
const LOCAL_POLL_SEC := 2.0

## Both ids (canonical), after a block landed: a pending trade or friend request between them is dropped.
signal blocked_pair(a: String, b: String)

var friends: Node = null
## character id -> account id ("" unknown).
var account_of: Callable = Callable()
## Unix seconds; injectable.
var unix_fn: Callable = func() -> int: return int(Time.get_unix_time_from_system())
## Client and UI: the own block list as last synced ({ handle, name, peer } rows).
var synced_blocked: Array = []
## party id -> its current peer id (0 offline), for the player menu to know a blocked body it looks at.
var peer_of: Callable = Callable()
var _polled := 0.0
var _bound: Array = []

func _init(owner_slice: Node = null) -> void:
	friends = owner_slice

func _ready() -> void:
	GameBus.social_block_intent.connect(_on_block_intent)
	GameBus.blocked_list_synced.connect(_on_blocked_synced)

func _process(delta: float) -> void:
	_polled += delta
	if _polled < LOCAL_POLL_SEC or friends == null or not friends.is_authoritative:
		return
	_polled = 0.0
	var local: String = str(friends.local_id.call())
	if local != "player" and local != "" and friends.store.is_online(local):
		deliver(local)

## Whether `by` blocks `who`.
func is_blocked(by: String, who: String) -> bool:
	by = friends._canon(by)
	who = friends._canon(who)
	return by != who and BlockRules.is_blocked(friends.store.blocked_of(by), who, account_of)

## Either one blocks the other.
func between(a: String, b: String) -> bool:
	return is_blocked(a, b) or is_blocked(b, a)

## `party` blocks (`on`) or unblocks `target`: a "@peer:<id>" token, or the public handle of a friend or of someone in
## its own block list. Returns { success, reason }.
func set_block(party: String, target: String, on: bool) -> Dictionary:
	if not friends.is_authoritative:
		GameBus.social_block_intent.emit(party, target, on)
		return { "success": false, "reason": "forwarded" }
	party = friends._canon(party)
	if party == "":
		return _no("friend.refused.nobody")
	if not friends._take_intent("block:" + party):
		return _no("friend.refused.rate")
	var other := ""
	if target.begins_with(RequestRules.PEER_PREFIX):
		other = friends._canon(RequestRules.resolve_target(target, friends.party_of_peer))
	else:
		var known: Array = friends.friends_of(party) if on else friends.store.blocked_of(party)
		for id: String in known:
			if target != "" and str(friends.handle_of.call(id)) == target:
				other = id
				break
	if other == "":
		return _no("friend.refused.nobody")
	if other == party:
		return _no("social.refused.self")
	var mine: Array = friends.store.blocked_of(party)
	if not on:
		mine.erase(other)
		if not friends.store.write_fields({ party: { "blocked": mine } }):
			return _no("social.refused.save")
		sync_blocked(party)
		return { "success": true, "reason": "" }
	if not mine.has(other):
		if mine.size() >= int(BlockRules.rules()["maxBlocked"]):
			return _no("social.refused.block_full")
		mine.append(other)
	var changes := { party: { "blocked": mine } }
	# The friendship ends with the block, in the same write. Nobody is told why it went.
	var was_friend: bool = friends.store.friends_of(party).has(other)
	if was_friend:
		changes[party]["friends"] = friends.store.friends_of(party).filter(func(x: Variant) -> bool: return str(x) != other)
		if friends.store.has_record(other):
			changes[other] = { "friends": friends.store.friends_of(other).filter(func(x: Variant) -> bool: return str(x) != party) }
	if not friends.store.write_fields(changes):
		return _no("social.refused.save")
	friends.drop_between(party, other)
	blocked_pair.emit(party, other)
	sync_blocked(party)
	if was_friend:
		friends.sync_list(party)
		friends.sync_list(other)
	return { "success": true, "reason": "" }

## The owner's block list: { handle, name, peer } per entry, by name.
func blocked_rows(party: String) -> Array:
	var out: Array = []
	for id: String in friends.store.blocked_of(friends._canon(party)):
		out.append({ "handle": str(friends.handle_of.call(id)), "name": friends._name(id),
				"peer": int(peer_of.call(id)) if peer_of.is_valid() else 0 })
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return str(x["name"]).to_lower() < str(y["name"]).to_lower())
	return out

## Host: send `party` its own block list, to it alone.
func sync_blocked(party: String) -> void:
	if not friends.is_authoritative:
		return
	party = friends._canon(party)
	if party == "":
		return
	if friends.is_local.call(party):
		GameBus.blocked_list_synced.emit(blocked_rows(party))
	elif friends.store.is_online(party):
		GameBus.blocked_list_notify.emit(party, blocked_rows(party))

## The offline friend `typed` names (handle first, then name, any case), "" for none.
func offline_friend(party: String, typed: String) -> String:
	var want := typed.to_lower()
	var named := ""
	for id: String in friends.friends_of(party):
		if friends.store.is_online(id):
			continue
		if str(friends.handle_of.call(id)).to_lower() == want:
			return id
		if named == "" and friends._name(id).to_lower() == want:
			named = id
	return named

## Host: leave `text` for the offline friend `to`. "" when stored, else a refusal key. A sender the recipient blocks
## is no longer their friend, so hears what any stranger would.
func send_letter(from: String, to: String, text: String) -> String:
	if not friends.is_authoritative:
		return BlockRules.UNAVAILABLE
	from = friends._canon(from)
	to = friends._canon(to)
	var r := BlockRules.rules()
	var clean := TextSanitize.clean(text.left(int(r["maxLength"])))
	if clean == "" or from == to or not friends.are_friends(from, to) or between(from, to):
		return BlockRules.UNAVAILABLE
	var now := int(unix_fn.call())
	var box := BlockRules.live_letters(friends.store.letters_of(to), now, int(r["ttlSeconds"]))
	var why := BlockRules.refusal(box, from, r)
	if why != "":
		return why
	box.append({ "from": from, "name": friends._name(from), "text": clean, "at": now })
	return "" if friends.store.write_fields({ to: { "letters": box } }) else "social.refused.save"

## Host: hand `party` its waiting letters once. They leave the record before they are sent; expired ones and those
## from a sender since blocked are dropped.
func deliver(party: String) -> void:
	if not friends.is_authoritative:
		return
	party = friends._canon(party)
	var box: Array = friends.store.letters_of(party)
	if box.is_empty() or not friends.store.write_fields({ party: { "letters": [] } }):
		return
	var rows: Array = []
	for l: Dictionary in BlockRules.live_letters(box, int(unix_fn.call()), int(BlockRules.rules()["ttlSeconds"])):
		if is_blocked(party, str(l["from"])):
			continue
		var name: String = friends._name(str(l["from"]))
		rows.append({ "name": name if name != "" else str(l["name"]), "text": str(l["text"]), "at": int(l["at"]) })
	if rows.is_empty():
		return
	if friends.is_local.call(party):
		GameBus.letters_delivered.emit(rows)
	else:
		GameBus.letters_notify.emit(party, rows)

## Pure: synced block rows as the client keeps them.
static func sanitize_rows(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for r in raw:
			if out.size() >= BlockRules.RecordSanitize.MAX_BLOCKED:
				break
			if r is Dictionary and r.get("handle") is String and str(r["handle"]) != "":
				var peer: Variant = r.get("peer", 0)
				out.append({ "handle": str(r["handle"]).left(32), "name": str(r.get("name", "")).left(64),
						"peer": int(peer) if (peer is int or peer is float) else 0 })
	return out

## Pure: delivered letter rows as the client shows them.
static func sanitize_letter_rows(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for r in raw:
			if out.size() >= BlockRules.RecordSanitize.MAX_LETTERS:
				break
			if r is Dictionary and r.get("text") is String:
				var at: Variant = r.get("at", 0)
				out.append({ "name": TextSanitize.clean(str(r.get("name", "")).left(64)),
						"text": TextSanitize.clean(str(r["text"]).left(BlockRules.RecordSanitize.MAX_LETTER_LENGTH)),
						"at": maxi(0, int(at)) if (at is int or at is float) else 0 })
	return out

## The packets, both ways: the owner's list and letters go to its peer alone; a client's intent goes to the host.
func bind(registry: Node, networking: Node) -> void:
	account_of = func(id: String) -> String:
		var roster: Variant = registry.get("roster") if is_instance_valid(registry) else null
		return str(roster.account_of(id)) if roster != null else ""
	peer_of = func(id: String) -> int: return int(registry.get_peer_id(id)) if is_instance_valid(registry) else 0
	var to_peer := func(to: String, payload: Dictionary) -> void:
		if not is_instance_valid(registry):
			return
		var peer: int = registry.get_peer_id(to)
		if peer > 1:
			GameBus.packet_send_requested.emit(peer, payload)
	_bound.append([GameBus.blocked_list_notify, func(to: String, rows: Array) -> void:
		to_peer.call(to, { "type": "blocked_list", "list": rows })])
	_bound.append([GameBus.letters_notify, func(to: String, rows: Array) -> void:
		to_peer.call(to, { "type": "letters", "list": rows })])
	_bound.append([GameBus.social_block_intent, func(_party: String, target: String, on: bool) -> void:
		if not friends.is_authoritative and is_instance_valid(networking) and networking.is_client():
			GameBus.packet_send_requested.emit(1, { "type": "block_intent", "target": target, "blocked": on })])
	for b in _bound:
		(b[0] as Signal).connect(b[1])

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	for b in _bound:
		if (b[0] as Signal).is_connected(b[1]):
			(b[0] as Signal).disconnect(b[1])
	_bound.clear()

func _on_block_intent(party: String, target: String, on: bool) -> void:
	if not friends.is_authoritative:
		return
	var r := set_block(party, target, on)
	if not bool(r["success"]) and not friends.is_local.call(party) and str(r["reason"]) != "friend.refused.rate":
		GameBus.system_message.emit(str(r["reason"]), [], party)

func _on_blocked_synced(rows: Array) -> void:
	synced_blocked = sanitize_rows(rows)

func _no(reason: String) -> Dictionary:
	return { "success": false, "reason": reason }
