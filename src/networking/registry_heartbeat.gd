extends Node
## Phase 298 — a public host's heartbeat: every `RegistryWire.HEARTBEAT_S` seconds (the first at once) it tells each
## registry its game port, status port, world name, region, protocol and player counts, over TCP so its source
## address cannot be spoofed, and over each address family a registry resolves to. A child of the networking slice
## while a `--public` dedicated server or a listen host with "Show in server list" ticked is hosting.
##
## Phase 299 — what it sends is the host's signed entry (`RegistryWire.signed_entry`), signed once per round with the
## host key and a sequence number that only grows: the Unix time in ms, or one more than the last when the clock has
## not moved past it. A registry refuses an entry no newer than the one it holds.
##
## Phase 392 — the entry signs the address it may be listed at, so a round first asks every registry which address it
## sees this host at. A registry could name a relay's address to have the host sign for it, so its word is taken only
## when it is one of this machine's own addresses, or the one most registries name (the first registry in the list
## decides a tie); `--public-address` settles it. A registry that names another address gets no heartbeat.

const RegistryClient := preload("res://src/networking/registry_client.gd")
const RegistryWire := preload("res://src/networking/registry_wire.gd")
const NetAddress := preload("res://src/networking/net_address.gd")

var registries: Array = []
## () -> Dictionary: {game_port, status_port, world_name, region, protocol, players, max_players}
var info: Callable = Callable()
## The host's key (`HostKey.load_or_create`).
var key: Dictionary = {}
## `--public-address`: the addresses (canonical, at most one per family) this host signs for, whatever registries say.
var public_addresses: Array = []
var interval_ms: int = RegistryWire.HEARTBEAT_S * 1000
var last_seq: int = 0
var sent: int = 0
var accepted: int = 0
var _client := RegistryClient.new()
var _next_ms: int = 0
## [{registry, ip (the registry's), address (what it sees this host at)}] of the round under way.
var _seen: Array = []
var _asking: bool = false

func _process(_delta: float) -> void:
	poll()

func _exit_tree() -> void:
	_client.cancel()

func poll(now_ms: int = Time.get_ticks_msec()) -> void:
	if now_ms >= _next_ms and not _client.busy() and info.is_valid():
		_next_ms = now_ms + interval_ms
		_seen.clear()
		_asking = _client.ask_addresses(registries, now_ms) > 0
	for r in _client.poll(now_ms):
		var msg: Dictionary = r["message"]
		if str(r["kind"]) == "address" and bool(r["ok"]) and str(msg.get("type", "")) == "address":
			var address := NetAddress.canonical_ip(str(msg.get("ip", "")))
			if address != "" and NetAddress.is_v6(address) == NetAddress.is_v6(NetAddress.canonical_ip(str(r["ip"]))):
				_seen.append({ "registry": r["registry"], "ip": r["ip"], "address": address })
			continue
		if bool(r["ok"]) and str(msg.get("type", "")) == "heartbeat_ok":
			accepted += 1
			print("[Registry] heartbeat to %s (%s): %s" % [r["registry"], r["ip"], "listed" if bool(msg.get("listed", false)) else "checking"])
		else:
			var why := str(msg.get("code", r["error"]))
			print("[Registry] heartbeat to %s (%s) failed: %s" % [r["registry"], r["ip"], why])
	if _asking and not _client.busy():
		_asking = false
		_announce(now_ms)

## The addresses are in: sign the entry once per address and send each registry the one for where it sees this host.
func _announce(now_ms: int) -> void:
	last_seq = next_seq(last_seq, int(Time.get_unix_time_from_system() * 1000.0))
	var own: Array = Array(IP.get_local_addresses()).map(func(a: String) -> String: return NetAddress.canonical_ip(a.get_slice("%", 0)))
	var fields: Dictionary = info.call()
	var signed := {}
	var targets: Array = []
	for s in accepted_views(_seen, registries, own, public_addresses):
		var address := str(s["address"])
		if not signed.has(address):
			signed[address] = RegistryWire.signed_entry(fields.merged({ "address": address }, true), key, last_seq)
		targets.append({ "registry": s["registry"], "ip": s["ip"], "signed": signed[address] })
	if targets.size() < _seen.size():
		print("[Registry] %d registries see this host at another address than the rest: not announced there" % (_seen.size() - targets.size()))
	sent += _client.send_heartbeats(targets, now_ms)

## Which of `seen` ({registry, ip, address}) this host signs for. Per family: with a fixed address, only that one; else
## one of `own` (this machine's), and of the rest the address most registries name, the earliest of `order` on a tie.
static func accepted_views(seen: Array, order: Array, own: Array, fixed: Array) -> Array:
	var out: Array = []
	for v6 in [true, false]:
		var fam := func(a: String) -> bool: return NetAddress.is_v6(a) == v6
		var views := seen.filter(func(s: Dictionary) -> bool: return fam.call(str(s["address"])))
		views.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return order.find(a["registry"]) < order.find(b["registry"]))
		var settled := fixed.filter(fam)
		if not settled.is_empty():
			out.append_array(views.filter(func(s: Dictionary) -> bool: return settled.has(s["address"])))
			continue
		var votes := {}
		for s in views:
			if not own.has(s["address"]):
				votes[s["address"]] = int(votes.get(s["address"], 0)) + 1
		var best := ""
		for a: String in votes:   # in `order`: a later address needs more votes
			if best == "" or int(votes[a]) > int(votes[best]):
				best = a
		out.append_array(views.filter(func(s: Dictionary) -> bool: return own.has(s["address"]) or s["address"] == best))
	return out

## The sequence number after `last` at Unix time `unix_ms`: the time, unless it has not passed `last`.
static func next_seq(last: int, unix_ms: int) -> int:
	return maxi(last + 1, unix_ms)
