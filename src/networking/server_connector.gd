extends RefCounted
## Phase 297 — what a client dials for a typed server address: the host and port from `NetAddress`, and for a host
## name that resolves to both IPv6 and IPv4, which of the two (Happy Eyeballs, RFC 8305).
##
## The race runs on the status query, not on ENet: a losing ENet attempt would be a half-open peer on the host, and
## `SceneMultiplayer` only learns of a connection made while it holds the peer. The IPv6 address is asked first, the
## IPv4 one STAGGER_MS later, and whichever answers first is dialled. With no answer by DECIDE_MS (a host with its
## status port off, or a firewall that drops it) the OS's first address is dialled, which is today's behaviour.
## IPv6 is not faster; it matters because a host behind IPv4 CGNAT can be reached on IPv6 with a firewall rule.

const NetAddress := preload("res://src/networking/net_address.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const ServerProbe := preload("res://src/networking/server_probe.gd")

const STAGGER_MS := 250
const DECIDE_MS := 1000

## The race's state, pure so the suite can step it with its own clock.
class Eyeballs:
	var v6 := ""
	var v4 := ""
	var fallback := ""
	var chosen := ""
	var _start := 0
	var _v4_sent := false

	## Start a race over `addresses` (resolver order). Returns the keys to query now ("v6"); a single family needs
	## no race and is chosen at once.
	func begin(addresses: Array, now_ms: int) -> Array:
		for a in addresses:
			var s := str(a)
			if NetAddress.is_v6(s):
				if v6 == "":
					v6 = s
			elif v4 == "":
				v4 = s
		fallback = str(addresses[0]) if not addresses.is_empty() else ""
		_start = now_ms
		if v6 == "" or v4 == "":
			chosen = fallback
			return []
		return ["v6"]

	## The keys whose query is due at `now_ms` (IPv4, STAGGER_MS after IPv6).
	func due(now_ms: int) -> Array:
		if chosen == "" and not _v4_sent and now_ms - _start >= STAGGER_MS:
			_v4_sent = true
			return ["v4"]
		return []

	## The first answer wins; later ones change nothing.
	func answered(key: String) -> void:
		if chosen == "":
			chosen = v6 if key == "v6" else v4

	## No answer by DECIDE_MS: the resolver's first address.
	func expire(now_ms: int) -> void:
		if chosen == "" and now_ms - _start >= DECIDE_MS:
			chosen = fallback

	func address_of(key: String) -> String:
		return v6 if key == "v6" else v4

## The longest a host name may take to resolve before the join goes on with ENet's own lookup.
const RESOLVE_MAX_MS := 5000

## Join `address` on `networking` (a NetworkingSlice): its host and port, a name raced as `resolve_join` says.
## A coroutine: `await` it. `tree` paces the wait (one frame at a time, the window stays live).
## Phase 323 — returns REFUSED (after emitting `GameBus.join_refused` with the reason) when the host's status answer
## names another protocol: since protocol 2 the game port speaks DTLS only, so dialling a host of another protocol
## would end in a handshake that silently never completes instead of the Join screen's reason.
static func join(networking: Node, address: String, tree: SceneTree) -> Error:
	status_unknown = false
	var target: Dictionary = await resolve_join(address, tree)
	if not bool(target["ok"]):
		return ERR_INVALID_PARAMETER
	var status: Dictionary = await query_status(str(target["host"]), int(target["port"]), tree)
	status_unknown = status.is_empty()
	var refusal := status_refusal(status)
	if not refusal.is_empty():
		print("[Networking] %s answers protocol %d, this client %d — not dialling (%s)" % [str(target["host"]),
			int(status["protocol"]), ServerStatus.PROTOCOL_VERSION, refusal["key"]])
		GameBus.join_refused.emit(str(refusal["key"]), refusal["args"])
		return REFUSED
	if not is_instance_valid(networking):
		return ERR_UNAVAILABLE
	return networking.join(str(target["host"]), int(target["port"]))

## What `join` returns when the host's status answer refused it (the reason was already emitted).
const REFUSED := ERR_UNAUTHORIZED
## True when the last `join` got no status answer and dialled anyway: its protocol was never checked, so a host of
## protocol 1 (plaintext) on a moved or closed status port ends in a DTLS handshake that never completes.
## `failure_key` then names that possibility instead of a bare "did not answer".
static var status_unknown := false

## The reason key to show for a failed join: `fail_unreachable` becomes `fail_unreachable_unknown` when the last
## join dialled without a status answer (`status_unknown`); any other key is returned as is.
static func failure_key(key: String) -> String:
	if status_unknown and key == "menu.join.fail_unreachable":
		return "menu.join.fail_unreachable_unknown"
	return key

## How long a join waits for the host's status answer before dialling anyway (a host with its status port off).
const STATUS_WAIT_MS := 1000

## The host's status answer (`ServerStatus.decode_answer`), or {} when none came within STATUS_WAIT_MS. A coroutine.
## An answer naming the dialled game port is taken at once; an answer from the same status port naming another game
## port (a router forwarding external 7000 to internal 7777 reports 7777) is kept and used if no exact one comes.
static func query_status(host: String, port: int, tree: SceneTree) -> Dictionary:
	var probe := ServerProbe.new()
	if probe.open() != OK:
		return {}
	var status_port := ServerStatus.default_status_port(port)
	var start := Time.get_ticks_msec()
	var sent_at := -100000
	var answers: Array = []
	while not has_exact(answers, port) and Time.get_ticks_msec() - start < STATUS_WAIT_MS:
		var now := Time.get_ticks_msec()
		if now - sent_at >= STATUS_WAIT_MS / 4:   # a lost datagram is asked again
			sent_at = now
			probe.query_ip(host, status_port, "join", now)
		for ans in probe.poll(now):
			answers.append(ans["status"])
		if not has_exact(answers, port):
			await tree.process_frame
	probe.close()
	return choose_status(answers, port)

static func has_exact(answers: Array, port: int) -> bool:
	return answers.any(func(st: Dictionary) -> bool: return int(st.get("game_port", -1)) == port)

## Which of the status `answers` (from the dialled host's status port) speaks for game `port`: the first naming it,
## else the first of any (a forwarded port), else {}. A pure step of `query_status`.
static func choose_status(answers: Array, port: int) -> Dictionary:
	for st in answers:
		if int((st as Dictionary).get("game_port", -1)) == port:
			return st
	return answers[0] if not answers.is_empty() else {}

## {key, args} when a status answer names a protocol this client does not speak, else {} (no answer, or the same
## protocol). Only the protocol: a build mismatch is still told by the host's hello (#706).
static func status_refusal(status: Dictionary) -> Dictionary:
	if status.is_empty():
		return {}
	var key := ServerStatus.protocol_refusal(ServerStatus.PROTOCOL_VERSION, int(status.get("protocol", ServerStatus.PROTOCOL_VERSION)))
	if key == "":
		return {}
	var theirs := ServerStatus.valid_version(status.get("game_version", null))
	return { "key": key, "args": [theirs if theirs != "" else "?", ServerStatus.game_version()] }

## {ok, host, port} for a literal address (dialled as given), or {} for a host name, which needs `resolve_join`.
## {ok: false} when `address` does not parse.
static func literal_target(address: String) -> Dictionary:
	var a := NetAddress.parse(address)
	if not bool(a["ok"]):
		return { "ok": false }
	if str(a["family"]) == NetAddress.FAMILY_NAME:
		return {}
	return { "ok": true, "host": str(a["host"]), "port": int(a["port"]) }

## {ok, host, port} to dial for `address` (already accepted by `NetAddress`). A coroutine that never blocks the main
## thread: the name resolves on the resolver queue and the race is polled once a frame (`tree`). A name with one
## family is dialled at once; a name that does not resolve in time is handed to ENet as is, which then fails the way
## it always did.
static func resolve_join(address: String, tree: SceneTree) -> Dictionary:
	var lit := literal_target(address)
	if not lit.is_empty():
		return lit
	var a := NetAddress.parse(address)
	var host := str(a["host"])
	var port := int(a["port"])
	var id := IP.resolve_hostname_queue_item(host, IP.TYPE_ANY)
	var addrs: Array = []
	if id != IP.RESOLVER_INVALID_ID:
		var until := Time.get_ticks_msec() + RESOLVE_MAX_MS
		while IP.get_resolve_item_status(id) == IP.RESOLVER_STATUS_WAITING and Time.get_ticks_msec() < until:
			await tree.process_frame
		if IP.get_resolve_item_status(id) == IP.RESOLVER_STATUS_DONE:
			addrs = Array(IP.get_resolve_item_addresses(id))
		IP.erase_resolve_item(id)
	var race := Eyeballs.new()
	var pending := race.begin(addrs, Time.get_ticks_msec())
	if race.chosen != "" or addrs.is_empty():
		return { "ok": true, "host": race.chosen if race.chosen != "" else host, "port": port }
	var probe := ServerProbe.new()
	if probe.open() != OK:
		return { "ok": true, "host": race.fallback, "port": port }
	var status_port := ServerStatus.default_status_port(port)
	while race.chosen == "":
		var now := Time.get_ticks_msec()
		for key in pending:
			probe.query_ip(race.address_of(str(key)), status_port, str(key), now)
		for ans in probe.poll(now):
			race.answered(str(ans["key"]))
		pending = race.due(now)
		race.expire(now)
		if race.chosen == "":
			await tree.process_frame
	probe.close()
	print("[Networking] %s resolves to both families — dialling %s" % [host, race.chosen])
	return { "ok": true, "host": race.chosen, "port": port }
