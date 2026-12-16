extends Node
## Phase 330 — friend requests, from the player menu (right-click another player). Host-authoritative: a client sends
## only the target (a peer token, never a player id it cannot know); the host checks the target is another player in
## range, records a pending request, and tells the target, who accepts or declines. An accepted request is recorded on
## both characters only (`friends_of`); the friends list itself is a later phase.

const RequestRules := preload("res://src/social/request_rules.gd")
const REQUEST_TTL := RequestRules.REQUEST_TTL
const REQUEST_RANGE := RequestRules.REQUEST_RANGE
const PEER_PREFIX := RequestRules.PEER_PREFIX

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

var _requests: Dictionary = {}   # id -> { id, from, to, at }
var _friends: Dictionary = {}    # party -> { other: true }
var _next_id: int = 0
var _bound: Array = []   # [signal, callable] pairs connected by bind()

func _ready() -> void:
	GameBus.friend_request_intent.connect(_on_request_intent)
	GameBus.friend_answer_intent.connect(_on_answer_intent)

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
		_link(r["from"], r["to"])
		GameBus.system_message.emit("friend.accepted", [_name(party)], _notice_target(r["from"]))
	return { "success": true, "reason": "", "accepted": accept }

func are_friends(a: String, b: String) -> bool:
	return (_friends.get(_canon(a), {}) as Dictionary).has(_canon(b))

func friends_of(party: String) -> Array:
	return (_friends.get(_canon(party), {}) as Dictionary).keys()

## Host: a party left (disconnect). Its pending requests, asked or received, are dropped at once instead of waiting out
## REQUEST_TTL (#887). Friendships stay: they belong to the character, not to the session (#888, see Phase 334).
func drop_for(party: String) -> void:
	party = _canon(party)
	for id in _requests.keys():
		var r: Dictionary = _requests[id]
		if r["from"] == party or r["to"] == party:
			_requests.erase(id)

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

func _link(a: String, b: String) -> void:
	if not _friends.has(a): _friends[a] = {}
	if not _friends.has(b): _friends[b] = {}
	_friends[a][b] = true
	_friends[b][a] = true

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
		answer(id, party, accept)

## Wire the slice into the game: who is who (registry, networking), where they are, and the packets. A client forwards
## intents to the host; the host sends a request to a remote target.
func bind(player: Node, registry: Node, networking: Node) -> void:
	var host_peer: int = 1
	name_of = func(party: String) -> String: return registry.character_name(registry.local_player_id if party == "player" else party)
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
	for b in _bound:
		(b[0] as Signal).connect(b[1])

## The bind() lambdas capture the registry and networking nodes; drop them with the slice so a later emit on the
## global bus never calls into a freed capture.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	for b in _bound:
		if (b[0] as Signal).is_connected(b[1]):
			(b[0] as Signal).disconnect(b[1])
	_bound.clear()
