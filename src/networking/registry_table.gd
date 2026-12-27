extends RefCounted
## Phase 298 — a registry's table of public servers. Pure (clock passed in), so the suite drives every rule.
##
## A heartbeat arrives from `source_ip` (the TCP connection's peer, never the body). Its entry, keyed by
## (source IP, game port, host key), is listed only after the host at that IP answered a status query on the heartbeat's status
## port (`probe_due` → the registry's prober → `probe_sent` / `probe_answered`), so a heartbeat cannot list someone
## else's IP: only the machine at the source address can answer at it. The answer must name the heartbeat's game
## port. A listed entry that changes its status port is unlisted and probed again. Every later heartbeat of a listed
## entry asks its status port once more, and the player counts the list reports come from those answers, never from
## the heartbeat body (a host cannot claim a full house to sort itself to the top without answering for it).
##
## An entry that missed MISSED_HEARTBEATS heartbeats is dropped (`sweep`); an unlisted entry whose back-probe went
## unanswered is dropped at once (its host heartbeats again to retry), so unverified entries cannot sit in the table.
## Limits are per *address bucket* (`bucket`): an IPv4 address, or an IPv6 /64 (one host usually owns a whole /64, so
## a per-/128 limit would be no limit). Per bucket: at most MAX_PER_ADDRESS entries and HEARTBEATS_PER_WINDOW
## heartbeats per heartbeat interval. In all: MAX_ENTRIES entries, of which at most MAX_PENDING unverified.
##
## Phase 299 — an entry is a host's signed entry (`RegistryWire.decode_entry`): the heartbeat's signature must verify
## under the entry's own key, a lower or equal sequence number than the one held for that host key at that address is
## refused ("stale"), and the back-probe counts only when the status answer is signed by the entry's key over the
## probe's nonce (`probe_answered`'s `verified`), so a copied entry replayed from another address is never listed.
## Entries also arrive by gossip from other registries (`offer_gossip`, then `take_gossip` on a verify budget): such an
## entry is back-probed from here before it is listed, re-probed every interval, refreshed only when a newer sequence
## number arrives, and dropped after GOSSIP_TTL_MS without one or at its first unanswered probe.
##
## Phase 392 — the entry signs the address it is listed at, which must be the heartbeat's source ("address" otherwise):
## the back-probe alone let a relay be listed for someone else's server, by replaying its entry and passing the probe
## and its signed answer on. Sequence numbers and entries are per host key: another key's entry at the same address and
## port never touches a server's, and is listed only if that key answers there itself.

const RegistryWire := preload("res://src/networking/registry_wire.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const NetAddress := preload("res://src/networking/net_address.gd")

const MAX_ENTRIES := 4096
const MAX_PENDING := 256
const MAX_PER_ADDRESS := 4
## Heartbeats one bucket may send per interval: one per entry, twice over (a restart, a retry).
const HEARTBEATS_PER_WINDOW := MAX_PER_ADDRESS * 2
## A back-probe that got no answer in this long is given up.
const PROBE_TIMEOUT_MS := 5000
## The most buckets the rate-limit table tracks in one window.
const MAX_RATE_SOURCES := 8192
## The grace past the third missed heartbeat before an entry goes (a live host's heartbeat a little late).
const DROP_GRACE_MS := 2000
## A gossiped entry with no newer sequence number for this long is dropped.
const GOSSIP_TTL_MS := 600000
## Gossip pushes one address bucket may make per gossip window (a configured peer, whose rounds come every
## `--gossip-s`, gets PEER_GOSSIP_PER_WINDOW), and the entries waiting to be verified in all.
const GOSSIP_PER_WINDOW := 4
const PEER_GOSSIP_PER_WINDOW := 60
const GOSSIP_WINDOW_MS := 60000
const MAX_GOSSIP_QUEUE := 512

## (decoded entry) -> bool: the signature check (`RegistryWire.verify_entry`). The suite's table-rule tests swap it
## for one that accepts any entry, so hundreds of heartbeats need no signatures; the signing tests keep the real one.
var verify_entry: Callable = RegistryWire.verify_entry
## Seconds between heartbeats.
var interval_s: int = RegistryWire.HEARTBEAT_S
## key → {ip, bucket, game_port, status_port, world_name, region, protocol, players, max_players, last_ms, listed,
##        probe_state ("" | "due" | "sent"), probe_ms, entry, source ("heartbeat" | "gossip"), answered_ms}.
##        `players` / `max_players` are the last status answer's; `entry` is the signed entry (`decode_entry`).
var entries: Dictionary = {}
## Bumped whenever what `listed()` returns may have changed (the registry caches its list reply on it).
var version: int = 0
var _rate_window_start: int = -1
var _rate: Dictionary = {}
var _pending: int = 0
## [{ip, entry}] gossiped entries waiting for `take_gossip`.
var _gossip_queue: Array = []
var _gossip_window_start: int = -1
var _gossip_rate: Dictionary = {}

func drop_after_ms() -> int:
	return RegistryWire.MISSED_HEARTBEATS * interval_s * 1000 + DROP_GRACE_MS

## The bucket an address's limits are counted in: an IPv4 address as itself, an IPv6 address as its /64 prefix.
static func bucket(ip: String) -> String:
	if not NetAddress.is_v6(ip):
		return ip
	var halves := ip.split("::")
	if halves.size() > 2:
		return ip
	var head: Array = Array(halves[0].split(":", false))
	var tail: Array = Array(halves[1].split(":", false)) if halves.size() == 2 else []
	if halves.size() == 2:
		while head.size() + tail.size() < 8:
			head.append("0")
	var groups: Array = head + tail
	# An IPv4-mapped or embedded tail ("::ffff:1.2.3.4") is one IPv4 address, counted as such.
	if not groups.is_empty() and str(groups[-1]).contains("."):
		return str(groups[-1])
	var out: Array = []
	for g in groups.slice(0, 4):
		out.append(("%x" % str(g).hex_to_int()))
	return ":".join(PackedStringArray(out)) + "::/64"

## A heartbeat `msg` (decoded JSON) from `source_ip`. Returns {ok: true, listed} or {ok: false, code}:
## "malformed", "address", "bad_signature", "stale", "rate_limited", "address_full", "registry_full".
func heartbeat(source_ip: String, msg: Dictionary, now_ms: int) -> Dictionary:
	var hb := RegistryWire.decode_heartbeat(msg)
	if hb.is_empty() or not source_ip.is_valid_ip_address():
		return { "ok": false, "code": "malformed" }
	source_ip = NetAddress.canonical_ip(source_ip)
	var b := bucket(source_ip)
	if not _admit(b, now_ms):
		return { "ok": false, "code": "rate_limited" }
	if str(hb["address"]) != source_ip:
		return { "ok": false, "code": "address" }
	var key := RegistryWire.entry_key(source_ip, int(hb["game_port"]), str(hb["key"]))
	var e: Dictionary = entries.get(key, {})
	if not e.is_empty() and int(hb["seq"]) <= int(e["entry"]["seq"]):
		return { "ok": false, "code": "stale" }
	if not verify_entry.call(hb):
		return { "ok": false, "code": "bad_signature" }
	if e.is_empty():
		if count_for(source_ip) >= MAX_PER_ADDRESS:
			return { "ok": false, "code": "address_full" }
		if entries.size() >= MAX_ENTRIES or _pending >= MAX_PENDING:
			return { "ok": false, "code": "registry_full" }
		e = _new_entry(source_ip, b, hb)
		entries[key] = e
		_pending += 1
	elif int(e["status_port"]) != int(hb["status_port"]):
		if bool(e["listed"]):
			if _pending >= MAX_PENDING:
				return { "ok": false, "code": "registry_full" }
			e["listed"] = false   # a new status port answers for itself before the entry is listed again
			_pending += 1
			version += 1
		e["probe_state"] = "due"
	elif str(e["probe_state"]) == "":
		e["probe_state"] = "due"   # a listed entry's counts are refreshed from its own answer
	_apply(e, hb)
	e["source"] = "heartbeat"
	e["last_ms"] = now_ms
	return { "ok": true, "listed": bool(e["listed"]) }

func _new_entry(ip: String, b: String, entry: Dictionary) -> Dictionary:
	return { "ip": ip, "bucket": b, "game_port": int(entry["game_port"]), "listed": false, "probe_state": "due",
		"probe_ms": 0, "players": 0, "max_players": 0, "answered_ms": 0, "entry": entry }

func _apply(e: Dictionary, entry: Dictionary) -> void:
	for k in ["status_port", "world_name", "region", "protocol"]:
		e[k] = entry[k]
	if int(e["entry"]["seq"]) != int(entry["seq"]) or e["entry"] != entry:
		version += 1
	e["entry"] = entry

## A gossip push from `source_ip` may be served: false when its address bucket is over GOSSIP_PER_WINDOW
## (PEER_GOSSIP_PER_WINDOW for a configured peer).
func admit_gossip(source_ip: String, now_ms: int, peer: bool = false) -> bool:
	if _gossip_window_start < 0 or now_ms - _gossip_window_start >= GOSSIP_WINDOW_MS:
		_gossip_window_start = now_ms
		_gossip_rate.clear()
	var b := bucket(source_ip)
	var n := int(_gossip_rate.get(b, 0))
	if n >= (PEER_GOSSIP_PER_WINDOW if peer else GOSSIP_PER_WINDOW) or (n == 0 and _gossip_rate.size() >= MAX_RATE_SOURCES):
		return false
	_gossip_rate[b] = n + 1
	return true

## Queue gossiped servers (`RegistryWire.decode_list(msg, "gossip")`, from a peer the caller trusts to gossip) for
## `take_gossip`. Returns how many were queued.
func queue_gossip(servers: Array) -> int:
	var queued := 0
	for s in servers.slice(0, RegistryWire.GOSSIP_BATCH):
		if _gossip_queue.size() >= MAX_GOSSIP_QUEUE:
			break
		_gossip_queue.append(s)
		queued += 1
	return queued

## Both: admit the push, then queue it. -1 when the source is over its rate.
func offer_gossip(source_ip: String, servers: Array, now_ms: int) -> int:
	if not admit_gossip(source_ip, now_ms):
		return -1
	return queue_gossip(servers)

## Verify and take at most `budget` queued gossip entries. Returns how many were taken (new or refreshed).
func take_gossip(now_ms: int, budget: int) -> int:
	var taken := 0
	while budget > 0 and not _gossip_queue.is_empty():
		var g: Dictionary = _gossip_queue.pop_front()
		var ip := str(g["address"])
		var key := RegistryWire.entry_key(ip, int(g["game_port"]), str(g["key"]))
		var e: Dictionary = entries.get(key, {})
		if not e.is_empty() and int(g["seq"]) <= int(e["entry"]["seq"]):
			continue   # an old entry changes nothing
		if e.is_empty() and (count_for(ip) >= MAX_PER_ADDRESS or entries.size() >= MAX_ENTRIES or _pending >= MAX_PENDING):
			continue
		budget -= 1
		var entry := g.duplicate()
		entry.erase("ip")
		entry.erase("players")
		if not verify_entry.call(entry):
			continue
		if e.is_empty():
			e = _new_entry(ip, bucket(ip), entry)
			e["source"] = "gossip"
			entries[key] = e
			_pending += 1
		elif int(e["status_port"]) != int(entry["status_port"]) and bool(e["listed"]):
			if _pending >= MAX_PENDING:
				continue
			e["listed"] = false
			_pending += 1
			version += 1
			e["probe_state"] = "due"
		_apply(e, entry)
		e["last_ms"] = now_ms
		taken += 1
	return taken

func gossip_queued() -> int:
	return _gossip_queue.size()

## The back-probes due now: [{key, ip, status_port, public_key}] (the key the answer must be signed by). Nothing is
## marked: the caller reports each one it really sent with `probe_sent`, so a probe the socket could not send stays due.
func probe_due() -> Array:
	var out: Array = []
	for key in entries:
		var e: Dictionary = entries[key]
		if str(e["probe_state"]) == "due":
			out.append({ "key": key, "ip": str(e["ip"]), "status_port": int(e["status_port"]),
				"public_key": e["entry"]["public_key"] })
	return out

func probe_sent(key: String, now_ms: int) -> void:
	var e: Dictionary = entries.get(key, {})
	if not e.is_empty() and str(e["probe_state"]) == "due":
		e["probe_state"] = "sent"
		e["probe_ms"] = now_ms

## The status answer to the back-probe for `key`, received from `from_ip`; `verified` when it is signed by the
## entry's key over the probe's nonce (`ServerProbe`). Counted when verified, from the entry's own IP and naming its
## game port: the entry is listed (or stays listed) with the answer's player counts. True when it counted. An answer
## that does not verify leaves the probe outstanding, so the entry is dropped (unlisted, or gossiped) when it times out.
func probe_answered(key: String, from_ip: String, status: Dictionary, verified: bool, now_ms: int = 0) -> bool:
	var e: Dictionary = entries.get(key, {})
	if e.is_empty() or str(e["probe_state"]) != "sent" or not verified:
		return false
	if from_ip != str(e["ip"]) or int(status.get("game_port", 0)) != int(e["game_port"]):
		return false
	e["probe_state"] = ""
	e["answered_ms"] = now_ms
	e["players"] = clampi(int(status.get("players", 0)), 0, 65535)
	e["max_players"] = clampi(int(status.get("max_players", 0)), 0, 65535)
	if not bool(e["listed"]):
		e["listed"] = true
		_pending -= 1
	version += 1
	return true

## Drop entries that missed their heartbeats, and unlisted entries whose back-probe timed out; a listed entry whose
## refresh probe timed out keeps its last counts. A gossiped entry goes after GOSSIP_TTL_MS with no newer sequence
## number or at its first unanswered probe, and is probed again every interval. Returns the keys dropped.
func sweep(now_ms: int) -> Array:
	var gone: Array = []
	for key in entries.keys():
		var e: Dictionary = entries[key]
		var gossiped := str(e.get("source", "heartbeat")) == "gossip"
		var timed_out := str(e["probe_state"]) == "sent" and now_ms - int(e["probe_ms"]) > PROBE_TIMEOUT_MS
		var expired := now_ms - int(e["last_ms"]) > (GOSSIP_TTL_MS if gossiped else drop_after_ms())
		if expired or (timed_out and (gossiped or not bool(e["listed"]))):
			_remove(key)
			gone.append(key)
		elif timed_out:
			e["probe_state"] = ""
		elif gossiped and str(e["probe_state"]) == "" and now_ms - int(e["answered_ms"]) >= interval_s * 1000:
			e["probe_state"] = "due"
	return gone

func _remove(key: String) -> void:
	var e: Dictionary = entries[key]
	if bool(e["listed"]):
		version += 1
	else:
		_pending -= 1
	entries.erase(key)

## The listed entries, as `RegistryWire.list_reply` takes them, most players first (at most MAX_LIST).
func listed() -> Array:
	var out: Array = []
	for key in entries:
		var e: Dictionary = entries[key]
		if bool(e["listed"]):
			out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["players"]) > int(b["players"]) if int(a["players"]) != int(b["players"]) \
			else label(a) < label(b))
	return out.slice(0, RegistryWire.MAX_LIST)

## An entry as the log names it: "ip|game port".
static func label(e: Dictionary) -> String:
	return "%s|%d" % [str(e["ip"]), int(e["game_port"])]

func pending_count() -> int:
	return _pending

## Entries in the bucket of `ip`.
func count_for(ip: String) -> int:
	var b := bucket(ip)
	var n := 0
	for key in entries:
		if str(entries[key]["bucket"]) == b:
			n += 1
	return n

func _admit(b: String, now_ms: int) -> bool:
	if _rate_window_start < 0 or now_ms - _rate_window_start >= interval_s * 1000:
		_rate_window_start = now_ms
		_rate.clear()
	var n := int(_rate.get(b, 0))
	if n >= HEARTBEATS_PER_WINDOW:
		return false
	if n == 0 and _rate.size() >= MAX_RATE_SOURCES:
		return false
	_rate[b] = n + 1
	return true
