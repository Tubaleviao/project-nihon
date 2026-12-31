extends Node
## Phase 330 — friend requests, from the player menu (right-click another player). Host-authoritative: a client sends
## only the target (a peer token, never a player id it cannot know); the host checks the target is another player in
## range, records a pending request, and tells the target, who accepts or declines. An accepted request is recorded on
## both characters (`friends_of`).
##
## Phase 336 — the friends list. A friendship lives in `store`: in memory when unbound, on the host's player records
## once bound (`RecordFriendStore`; both sides written in one transaction, so a crash between them cannot split it).
## A listed friend counts when its character still exists and, if its record is in memory, lists the owner back; an
## offline friend's list is not read back from disk (one connect would otherwise parse hundreds of records). `list_for`
## is the owner's view (name, online, last seen, the friend's public handle) and is synced to the owner's peer alone.
## Unfriend (`remove`) is an owner intent, validated and rate-limited; a friend's connect and disconnect resync the
## lists and tell the other side (`friend_presence_notify`).

const RequestRules := preload("res://src/social/request_rules.gd")
const REQUEST_TTL := RequestRules.REQUEST_TTL
const REQUEST_RANGE := RequestRules.REQUEST_RANGE
const PEER_PREFIX := RequestRules.PEER_PREFIX
const FriendStore := preload("res://src/social/friend_store.gd")
const RecordFriendStore := preload("res://src/social/record_friend_store.gd")
const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")
const SocialSlice := preload("res://src/social/social_slice.gd")
const BlockRules := preload("res://src/social/block_rules.gd")

## Phase 336 — seconds between two unfriend (or list) intents from one party; a faster one is refused.
const INTENT_INTERVAL := 1.0
## Most parties the per-party intent clock remembers (it starts over past it).
const MAX_INTENT_ENTRIES := 4096
## Most entries one synced list carries (the record keeps at most `RecordSanitize.MAX_FRIENDS`).
const MAX_LIST := RecordSanitize.MAX_FRIENDS

var is_authoritative: bool = true
var now_fn: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## party id -> Vector3 or null (set by game_root). Unset skips the range check; a null position refuses (#887).
var position_of: Callable = Callable()
## peer id -> party id ("player" for the host's own body), "" when unknown.
var party_of_peer: Callable = Callable()
## party id -> display name.
var name_of: Callable = Callable()
## True for the party that is this machine's own body.
var is_local: Callable = func(party: String) -> bool: return party == "player"

## #887: one key per character. The host's own body is "player" to the UI and the menu, but its registry id to
## everyone else; `canon` maps the first to the second so a friendship is recorded under one id (identity when unbound).
var canon: Callable = func(party: String) -> String: return party

## This machine's own player id (the registry's), so a host-asker's notice is not broadcast.
var local_id: Callable = func() -> String: return "player"

## Phase 336 — party id -> the public handle another player may see (never the raw id). Identity when unbound.
var handle_of: Callable = func(party: String) -> String: return party

## Phase 336 — where friendships are kept (see `FriendStore`). The host's `bind` swaps in a `RecordFriendStore`.
var store: RefCounted = FriendStore.new()

## Phase 336 — client and UI: the owner's list as last synced by the host (`list_for` rows).
var synced_list: Array = []
## Phase 345 — every online character id (set by `bind`).
var online_fn: Callable = func() -> Array: return []

## Phase 345 — blocking and letters.
var social: Node = SocialSlice.new(self)

var _requests: Dictionary = {}   # id -> { id, from, to, at }
var _intent_at: Dictionary = {}   # party -> now_fn time of the last unfriend / list intent
var _next_id: int = 0
var _bound: Array = []   # [signal, callable] pairs connected by bind()

func _ready() -> void:
	add_child(social)
	GameBus.friend_request_intent.connect(_on_request_intent)
	GameBus.friend_answer_intent.connect(_on_answer_intent)
	GameBus.friend_remove_intent.connect(_on_remove_intent)
	GameBus.friends_list_intent.connect(_on_list_intent)
	GameBus.friends_list_synced.connect(_on_list_synced)

func _process(_delta: float) -> void:
	if is_authoritative:
		expire()

## Ask `to` (a party id, or "@peer:<id>") to be friends. Returns { success, reason, id }; the reason is a
## `friend.refused.*` key. A client forwards the intent and answers "forwarded".
func request(from: String, to: String) -> Dictionary:
	if not is_authoritative:
		GameBus.friend_request_intent.emit(from, to)
		return { "success": false, "reason": "forwarded", "id": "" }
	to = _canon(RequestRules.resolve_target(to, party_of_peer))
	from = _canon(from)
	if to == "" or from == "":
		return _no("friend.refused.nobody")
	if from == to:
		return _no("friend.refused.self")
	if social.between(from, to):
		return _no(BlockRules.UNAVAILABLE)
	if are_friends(from, to):
		return _no("friend.refused.already")
	for id in _requests:
		var r: Dictionary = _requests[id]
		if (r["from"] == from and r["to"] == to) or (r["from"] == to and r["to"] == from):
			return _no("friend.refused.busy")
	if not _in_range(from, to):
		return _no("friend.refused.range")
	var id := "friend_%d" % _next_id
	_next_id += 1
	_requests[id] = { "id": id, "from": from, "to": to, "at": float(now_fn.call()) }
	if is_local.call(to):
		GameBus.friend_request_received.emit(id, _name(from))
	else:
		GameBus.friend_request_notify.emit(id, to, _name(from))
	return { "success": true, "reason": "", "id": id }

## The pending request addressed to `party`, or {}.
func request_for(party: String) -> Dictionary:
	party = _canon(party)
	for id in _requests:
		if _requests[id]["to"] == party:
			return (_requests[id] as Dictionary).duplicate()
	return {}

## The target answers. Only the invited party may; an accepted request is recorded on both characters.
func answer(id: String, party: String, accept: bool) -> Dictionary:
	if not is_authoritative:
		GameBus.friend_answer_intent.emit(id, party, accept)
		return { "success": false, "reason": "forwarded" }
	party = _canon(party)
	var r: Variant = _requests.get(id, null)
	if not (r is Dictionary) or r["to"] != party:
		return _no("friend.refused.not_target")
	_requests.erase(id)
	if accept:
		var why := _link(r["from"], r["to"])
		if why != "":
			# Phase 336: a full list, or the two-sided write failed and changed nothing; the asker is told by `answer`, a remote answerer by the answer handler.
			GameBus.system_message.emit(why, [], _notice_target(r["from"]))
			return _no(why)
		GameBus.system_message.emit("friend.accepted", [_name(party)], _notice_target(r["from"]))
		sync_list(r["from"])
		sync_list(r["to"])
	return { "success": true, "reason": "", "accepted": accept }

## Both characters list each other (Phase 336: one side alone is not a friendship).
func are_friends(a: String, b: String) -> bool:
	a = _canon(a)
	b = _canon(b)
	return a != b and store.friends_of(a).has(b) and store.friends_of(b).has(a)

## The party's friends: the ids its record lists whose character exists and, when loaded, lists it back.
func friends_of(party: String) -> Array:
	party = _canon(party)
	var out: Array = []
	for f in store.friends_of(party):
		var fid := str(f)
		if store.has_record(fid) and (not store.is_loaded(fid) or store.friends_of(fid).has(party)):
			out.append(fid)
	return out

## Phase 336 — the owner's friends list: per friend { handle, name, online, last_seen } (last_seen: unix seconds of
## the last disconnect, 0 while online or unknown), online first, then by name. Host-side; the handle is the public
## one (`handle_of`), never a player id.
func list_for(party: String) -> Array:
	var rows: Array = []
	for f: String in friends_of(party):
		var online: bool = bool(store.is_online(f))
		rows.append({ "handle": str(handle_of.call(f)) if handle_of.is_valid() else f, "name": _name(f),
				"online": online, "last_seen": 0.0 if online else float(store.last_seen(f)) })
	return sort_rows(rows).slice(0, MAX_LIST)

## Pure: friend rows online first, then by name (case-insensitive), then by handle.
static func sort_rows(rows: Array) -> Array:
	var out := rows.duplicate(true)
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		if bool(x["online"]) != bool(y["online"]):
			return bool(x["online"])
		var nx := str(x["name"]).to_lower()
		var ny := str(y["name"]).to_lower()
		if nx != ny:
			return nx < ny
		return str(x["handle"]) < str(y["handle"]))
	return out

## Phase 336 — host: send `party` its own list (the host's body gets it on the bus, a remote party through
## `friends_list_notify`, which `bind` turns into a packet to that party's peer alone).
func sync_list(party: String) -> void:
	if not is_authoritative:
		return
	party = _canon(party)
	if party == "":
		return
	var rows := list_for(party)
	if is_local.call(party):
		GameBus.friends_list_synced.emit(rows)
	elif store.is_online(party):
		GameBus.friends_list_notify.emit(party, rows)

## Phase 336 — the owner asks to stop being friends with the friend whose public handle is `handle`. Returns
## { success, reason }; a refusal is a `friend.refused.*` key. Both records change together; the other side is told if
## online, and both lists are resynced. A client forwards the intent.
func remove(party: String, handle: String) -> Dictionary:
	if not is_authoritative:
		GameBus.friend_remove_intent.emit(party, handle)
		return { "success": false, "reason": "forwarded" }
	party = _canon(party)
	if party == "":
		return _no("friend.refused.nobody")
	if not _take_intent(party):
		return _no("friend.refused.rate")
	var other := ""
	for f: String in friends_of(party):
		if handle != "" and str(handle_of.call(f) if handle_of.is_valid() else f) == handle:
			other = f
			break
	if other == "":
		return _no("friend.refused.not_friend")
	var mine: Array = store.friends_of(party).filter(func(x: Variant) -> bool: return str(x) != other)
	var theirs: Array = store.friends_of(other).filter(func(x: Variant) -> bool: return str(x) != party)
	if not store.write_pair(party, mine, other, theirs):
		return _no("friend.refused.save")
	if store.is_online(other):
		GameBus.system_message.emit("friend.removed_by", [_name(party)], _notice_target(other))
	sync_list(party)
	sync_list(other)
	return { "success": true, "reason": "" }

## Phase 336 — host: `party` connected (`online`) or left. Its friends who are online get their list resynced and a
## presence notice; the party gets its own list on joining.
func note_presence(party: String, online: bool) -> void:
	if not is_authoritative:
		return
	party = _canon(party)
	if party == "":
		return
	store.note_online(party, online)
	_resync_blockers(party)
	for f: String in friends_of(party):
		if not store.is_online(f):
			continue
		sync_list(f)
		if is_local.call(f):
			GameBus.friend_presence_changed.emit(_name(party), online)
		else:
			GameBus.friend_presence_notify.emit(f, _name(party), online)
	if online:
		sync_list(party)
		social.sync_blocked(party)
		social.deliver(party)

## Phase 345 — the pending requests between `a` and `b`, either way, go (one of them blocked the other).
func drop_between(a: String, b: String) -> void:
	for id in _requests.keys():
		var r: Dictionary = _requests[id]
		if (r["from"] == a and r["to"] == b) or (r["from"] == b and r["to"] == a):
			_requests.erase(id)

## Phase 345 — a blocked player's peer changes with their connection: resync the lists that name them.
func _resync_blockers(party: String) -> void:
	for pid: String in online_fn.call():
		if pid != party and store.blocked_of(pid).has(party):
			social.sync_blocked(pid)

## Client or host UI: ask for the own list again (opening the Friends window). The host answers at once; a client
## asks the host, which rate-limits it.
func refresh_own() -> void:
	if is_authoritative:
		sync_list("player")
		social.sync_blocked("player")
	else:
		GameBus.friends_list_intent.emit("player")

## Host: a party left (disconnect). Its pending requests, asked or received, are dropped at once instead of waiting out
## REQUEST_TTL (#887). Friendships stay: they belong to the character, not to the session (#888, see Phase 334).
func drop_for(party: String) -> void:
	party = _canon(party)
	for id in _requests.keys():
		var r: Dictionary = _requests[id]
		if r["from"] == party or r["to"] == party:
			_requests.erase(id)
	# The intent clocks stay: erasing them would let a reconnect loop skip the unfriend / list rate limits
	# (they expire by time, and `_take_intent` bounds the table).

func _canon(party: String) -> String:
	if party == "" or not canon.is_valid():
		return party
	return str(canon.call(party))

func expire() -> void:
	var now := float(now_fn.call())
	for id in _requests.keys():
		var r: Dictionary = _requests[id]
		var age: float = now - float(r["at"])
		if age >= REQUEST_TTL or age < 0.0:
			_requests.erase(id)

## The asker's own id as the message target: an empty target would broadcast the acceptance to every player.
func _notice_target(asker: String) -> String:
	if is_local.call(asker) and local_id.is_valid():
		return str(local_id.call())
	return asker

## Record a friendship on both characters at once. "" when it landed, else the refusal key: a list is full, or the
## write failed (nothing changed). Ids of characters that no longer exist are pruned from both lists on the way.
func _link(a: String, b: String) -> String:
	var la: Array = store.friends_of(a).filter(func(x: Variant) -> bool: return str(x) != b and store.has_record(str(x)))
	var lb: Array = store.friends_of(b).filter(func(x: Variant) -> bool: return str(x) != a and store.has_record(str(x)))
	if la.size() >= RecordSanitize.MAX_FRIENDS or lb.size() >= RecordSanitize.MAX_FRIENDS:
		return "friend.refused.full"
	la.append(b)
	lb.append(a)
	return "" if bool(store.write_pair(a, la, b, lb)) else "friend.refused.save"

## One unfriend (key: the party) or list request (key: "list:" + party) per INTENT_INTERVAL. True when this one may go ahead.
func _take_intent(party: String) -> bool:
	var now := float(now_fn.call())
	var last: float = float(_intent_at.get(party, -1.0e12))
	if now - last < INTENT_INTERVAL and now >= last:
		return false
	if _intent_at.size() >= MAX_INTENT_ENTRIES:
		_intent_at.clear()
	_intent_at[party] = now
	return true

func _no(reason: String) -> Dictionary:
	return { "success": false, "reason": reason, "id": "" }

func _name(party: String) -> String:
	return str(name_of.call(party)) if name_of.is_valid() else party

func _in_range(a: String, b: String) -> bool:
	return RequestRules.in_range(position_of, a, b)

func _on_request_intent(from: String, to: String) -> void:
	if not is_authoritative:
		return
	var r: Dictionary = request(from, to)
	if not bool(r["success"]) and not is_local.call(from):
		GameBus.system_message.emit(str(r["reason"]), [], from)

func _on_answer_intent(id: String, party: String, accept: bool) -> void:
	if is_authoritative:
		var r: Dictionary = answer(id, party, accept)
		# The asker was told by `answer`; a remote answerer is told here (the host's own UI toasts the return).
		if not bool(r["success"]) and not is_local.call(party) and str(r["reason"]) != "friend.refused.rate":
			GameBus.system_message.emit(str(r["reason"]), [], party)

func _on_remove_intent(party: String, handle: String) -> void:
	if not is_authoritative:
		return
	var r: Dictionary = remove(party, handle)
	# A rate-limited intent gets no reply: a client spamming the intent must not get a packet back for each.
	if not bool(r["success"]) and not is_local.call(party) and str(r["reason"]) != "friend.refused.rate":
		GameBus.system_message.emit(str(r["reason"]), [], party)

func _on_list_intent(party: String) -> void:
	if is_authoritative and not is_local.call(party) and _take_intent("list:" + _canon(party)):
		sync_list(party)
		social.sync_blocked(party)

## Client and host UI: keep the last list the host sent.
func _on_list_synced(rows: Array) -> void:
	synced_list = sanitize_rows(rows)

## Pure: a synced list as the client keeps it — well-formed rows only, bounded strings, at most MAX_LIST, sorted.
static func sanitize_rows(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for r in raw:
		if out.size() >= MAX_LIST:
			break
		if not (r is Dictionary) or not (r.get("handle", null) is String) or str(r["handle"]) == "":
			continue
		var seen: Variant = r.get("last_seen", 0.0)
		out.append({ "handle": str(r["handle"]).left(32), "name": str(r.get("name", "")).left(64),
				"online": bool(r.get("online", false)),
				"last_seen": maxf(0.0, float(seen)) if (seen is int or seen is float) else 0.0 })
	return sort_rows(out)

## Wire the slice into the game: who is who (registry, networking), where they are, and the packets. A client forwards
## intents to the host; the host sends a request to a remote target.
func bind(player: Node, registry: Node, networking: Node) -> void:
	var host_peer: int = 1
	name_of = func(party: String) -> String:
		var pid: String = registry.local_player_id if party == "player" else party
		var n: String = registry.character_name(pid)
		return n if n != "" else str(registry.public_handle(pid))
	handle_of = func(party: String) -> String: return str(registry.public_handle(party))
	online_fn = func() -> Array:
		if not registry.has_method("get_online_player_ids"):
			return []
		var ids: Array = registry.get_online_player_ids()
		var local: String = str(registry.local_player_id)
		return ids if local == "" or ids.has(local) else ids + [local]
	social.bind(registry, networking)
	local_id = func() -> String: return str(registry.local_player_id)
	is_local = func(party: String) -> bool: return party == "player" or (party != "" and party == registry.local_player_id)
	canon = func(party: String) -> String:
		return str(registry.local_player_id) if party == "player" and str(registry.local_player_id) != "" else party
	party_of_peer = func(peer: int) -> String:
		if peer == host_peer:
			return "player" if networking.is_host() else ""
		return networking.get_player_id(peer)
	position_of = func(party: String) -> Variant:
		if is_local.call(party):
			return player.get_position() if player != null and is_instance_valid(player) else null
		var peer: int = registry.get_peer_id(party)
		if peer > 0 and networking.has_last_known_state(peer):
			return networking.get_last_known_state(peer)
		return null
	_bound.append([GameBus.friend_request_notify, func(id: String, to: String, from_name: String) -> void:
		if not is_instance_valid(registry):
			return
		var peer: int = registry.get_peer_id(to)
		if peer > host_peer:
			GameBus.packet_send_requested.emit(peer, { "type": "friend_request", "id": id, "from_name": from_name })])
	_bound.append([GameBus.friend_request_intent, func(_from: String, to: String) -> void:
		if not is_authoritative and is_instance_valid(networking) and networking.is_client():
			GameBus.packet_send_requested.emit(host_peer, { "type": "friend_request_intent", "to": to })])
	_bound.append([GameBus.friend_answer_intent, func(id: String, _party: String, accept: bool) -> void:
		if not is_authoritative and is_instance_valid(networking) and networking.is_client():
			GameBus.packet_send_requested.emit(host_peer, { "type": "friend_answer_intent", "request_id": id, "accept": accept })])
	# Phase 336 — the owner's list and a friend's presence reach that party's peer alone; a client's unfriend and
	# list intents go to the host.
	_bound.append([GameBus.friends_list_notify, func(to: String, rows: Array) -> void:
		if not is_instance_valid(registry):
			return
		var peer: int = registry.get_peer_id(to)
		if peer > host_peer:
			GameBus.packet_send_requested.emit(peer, { "type": "friends_list", "list": rows })])
	_bound.append([GameBus.friend_presence_notify, func(to: String, friend_name: String, online: bool) -> void:
		if not is_instance_valid(registry):
			return
		var peer: int = registry.get_peer_id(to)
		if peer > host_peer:
			GameBus.packet_send_requested.emit(peer, { "type": "friend_presence", "name": friend_name, "online": online })])
	_bound.append([GameBus.friend_remove_intent, func(_party: String, handle: String) -> void:
		if not is_authoritative and is_instance_valid(networking) and networking.is_client():
			GameBus.packet_send_requested.emit(host_peer, { "type": "friend_remove_intent", "handle": handle })])
	_bound.append([GameBus.friends_list_intent, func(_party: String) -> void:
		if not is_authoritative and is_instance_valid(networking) and networking.is_client():
			GameBus.packet_send_requested.emit(host_peer, { "type": "friends_list_intent" })])
	for b in _bound:
		(b[0] as Signal).connect(b[1])

## Phase 336 — host: keep friendships on the player records. `before_write` joins the threaded autosave first.
func bind_records(registry: Node, persistence: Node, before_write: Callable = Callable()) -> void:
	store = RecordFriendStore.new(registry, persistence, before_write)

## The bind() lambdas capture the registry and networking nodes; drop them with the slice so a later emit on the
## global bus never calls into a freed capture.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	for b in _bound:
		if (b[0] as Signal).is_connected(b[1]):
			(b[0] as Signal).disconnect(b[1])
	_bound.clear()
