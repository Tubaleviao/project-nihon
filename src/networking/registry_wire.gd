extends RefCounted
## Phase 298 — the server list's wire: what a public host, a registry and a client say to each other over TCP.
##
## Every message is one frame: a big-endian u32 byte length, then that many bytes of UTF-8 JSON (an object). A frame
## longer than its cap is never read: the reader stops at the length, so a peer cannot make the other side buffer
## more than the cap. A connection carries one request and one reply, then closes.
##
##   heartbeat (host → registry): {type: "heartbeat", entry: {alg, key, world_id, seq, game_port, status_port,
##                                 world_name, region, protocol, max_players}, sig} (Phase 299: the entry signed by the
##                                 host key, `entry_bytes`). The registry takes the host's IP from the TCP connection,
##                                 never from the body (a body's "ip"/"address"/"host" is ignored).
##   reply:                       {type: "heartbeat_ok", listed: bool, interval_s} or {type: "error", code}
##   list (client → registry):    {type: "list"}
##   reply:                       {type: "list", servers: [{ip, entry, sig, players}]}, at most MAX_LIST entries,
##                                 MAX_LIST_BYTES in all; `players` is the registry's last status answer, unsigned.
##   gossip (registry → registry): {type: "gossip", servers: [{ip, entry, sig}]}, at most GOSSIP_BATCH entries and
##                                 MAX_GOSSIP_BYTES; reply {type: "gossip_ok", queued, servers: [...]} (a batch of the
##                                 receiver's own listed entries: push-pull) or {type: "error", code}. Only a configured
##                                 peer's push is queued; anyone within the rate gets the pull.
##
## Everything read is untrusted: `decode_heartbeat` and `decode_list` keep only well-formed fields, cut text to its
## cap, and a list over MAX_LIST is truncated (the extra entries are dropped, not trusted).

const NetAddress := preload("res://src/networking/net_address.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")

## The registry's port when an address names none.
const DEFAULT_PORT := 7700
## Seconds between a public host's heartbeats; a registry drops an entry that missed three.
const HEARTBEAT_S := 30
const MISSED_HEARTBEATS := 3
## A heartbeat or a list query is small; a list reply or a gossip push may be larger (a registry reads requests up to
## MAX_GOSSIP_BYTES).
const MAX_REQUEST_BYTES := 1024
const MAX_LIST := 256
const MAX_LIST_BYTES := 196608   # Phase 299: 256 signed entries (~600 bytes each) fit
## A connection that has not finished its exchange in this long is closed.
const EXCHANGE_TIMEOUT_MS := 5000

## Phase 299 — signed entries and gossip.
const ENTRY_DOMAIN := "nihon-entry-v1|"
const ENTRY_FIELDS := ["alg", "key", "world_id", "seq", "game_port", "status_port", "world_name", "region", "protocol",
	"max_players"]
## Entries one gossip push carries at most, and its frame's cap.
const GOSSIP_BATCH := 64
const MAX_GOSSIP_BYTES := 65536
## Seconds between a registry's gossip rounds (`--gossip-s` changes it).
const GOSSIP_S := 180
## Addresses a merged entry keeps for one host key, and the most one answer may add to it.
const MAX_IPS := 8
const MAX_IPS_PER_LIST := 2
## Other signed entries a merged entry keeps for one key, to fall back to when its signature fails.
const MAX_CANDIDATES := 3

## The region tags a host may announce; each is the catalog key `menu.region.<tag>`. "" is "no region".
const REGIONS := ["", "sa", "na", "eu", "af", "as", "oc"]

## A frame: u32 big-endian length + UTF-8 JSON of `msg`. Empty when the JSON is over `cap`.
static func frame(msg: Dictionary, cap: int = MAX_REQUEST_BYTES) -> PackedByteArray:
	var body := JSON.stringify(msg).to_utf8_buffer()
	if body.size() > cap:
		return PackedByteArray()
	var n := body.size()
	var out := PackedByteArray([(n >> 24) & 0xFF, (n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF])
	out.append_array(body)
	return out

## Frames from a byte stream. `push` the bytes read; `take` returns the first whole message once it arrived, {} while
## it has not, and sets `error` (then never reads further) on a length over `cap` or a body that is not a JSON object.
class Reader:
	extends RefCounted
	var cap: int
	var error: String = ""
	var _buf := PackedByteArray()

	func _init(max_bytes: int) -> void:
		cap = max_bytes

	func push(bytes: PackedByteArray) -> void:
		if error != "":
			return
		_buf.append_array(bytes)
		# Never hold more than one frame's worth: a peer that keeps sending past it is cut off.
		if _buf.size() > cap + 4:
			var n := _length()
			if n < 0 or n > cap:
				error = "oversize"

	## How many bytes the reader still wants before a frame is whole (at most cap + 4 in all).
	func wanted() -> int:
		if _buf.size() < 4:
			return 4 - _buf.size()
		var n := _length()
		if n < 0 or n > cap:
			return 0
		return maxi(0, 4 + n - _buf.size())

	func take() -> Dictionary:
		if error != "" or _buf.size() < 4:
			return {}
		var n := _length()
		if n < 0 or n > cap:
			error = "oversize"
			return {}
		if _buf.size() < 4 + n:
			return {}
		var body := _buf.slice(4, 4 + n)
		_buf = _buf.slice(4 + n)
		var json := JSON.new()
		if json.parse(body.get_string_from_utf8()) != OK or not (json.data is Dictionary):
			error = "malformed"
			return {}
		return json.data

	## The big-endian u32 at the head of the buffer, -1 while shorter than 4.
	func _length() -> int:
		if _buf.size() < 4:
			return -1
		return (int(_buf[0]) << 24) | (int(_buf[1]) << 16) | (int(_buf[2]) << 8) | int(_buf[3])

# ---------------------------------------------------------------------------
# Messages
# ---------------------------------------------------------------------------

## Phase 299 — the signed entry a host announces for `info` ({game_port, status_port, world_name, region, protocol,
## max_players}) with sequence number `seq`, signed by `key` (`HostKey`): {entry: {...}, sig: hex}. The fields are
## normalised before signing, so a reader's normalisation never changes what was signed.
static func signed_entry(info: Dictionary, key: Dictionary, seq: int) -> Dictionary:
	var e := {
		"alg": HostKey.ALGORITHM,
		"key": (key.get("public_key", PackedByteArray()) as PackedByteArray).hex_encode(),
		"world_id": str(key.get("world_id", "")),
		"seq": seq,
		"game_port": int(info.get("game_port", 0)),
		"status_port": int(info.get("status_port", 0)),
		"world_name": _text(ServerStatus.clean_text(str(info.get("world_name", ""))).left(64), ServerStatus.NAME_MAX_BYTES),
		"region": region_of(info.get("region", "")),
		"protocol": clampi(int(info.get("protocol", ServerStatus.PROTOCOL_VERSION)), 0, 65535),
		"max_players": clampi(int(info.get("max_players", 0)), 0, 65535),
	}
	var sig := Ed25519.sign(key.get("seed", PackedByteArray()), entry_bytes(e))
	return { "entry": e, "sig": sig.hex_encode() }

## The heartbeat a host sends: its signed entry (`signed_entry`). Player counts are not sent: the registry takes them
## from the host's own status answer.
static func heartbeat(signed: Dictionary) -> Dictionary:
	return { "type": "heartbeat", "entry": signed.get("entry", {}), "sig": str(signed.get("sig", "")) }

## The bytes an entry's signature covers: ENTRY_DOMAIN, then every ENTRY_FIELDS value as UTF-8 text with a u16 length.
static func entry_bytes(e: Dictionary) -> PackedByteArray:
	var out := ENTRY_DOMAIN.to_utf8_buffer()
	for f in ENTRY_FIELDS:
		var t := str(e.get(f, "")).to_utf8_buffer()
		out.append(t.size() >> 8)
		out.append(t.size() & 0xFF)
		out.append_array(t)
	return out

## A signed entry from untrusted input ({entry, sig} as on the wire) → its fields, plus `sig` (bytes) and
## `public_key` (bytes), or {} when any field is malformed, an algorithm this build does not accept, or text that
## normalising would change. The signature is NOT checked here (it costs CPU): `verify_entry` does it, on a budget.
static func decode_entry(raw_entry: Variant, raw_sig: Variant) -> Dictionary:
	if not (raw_entry is Dictionary):
		return {}
	var r: Dictionary = raw_entry
	var alg := str(r.get("alg", ""))
	if not HostKey.ACCEPTED.has(alg):
		return {}
	var pk := HostKey.hex_bytes(r.get("key", null), Ed25519.PUBLIC_KEY_BYTES)
	var sig := HostKey.hex_bytes(raw_sig, Ed25519.SIGNATURE_BYTES)
	var world_id := str(r.get("world_id", "")) if r.get("world_id", null) is String else ""
	if pk.is_empty() or sig.is_empty() or HostKey.hex_bytes(world_id, HostKey.WORLD_ID_BYTES).is_empty():
		return {}
	var seq := _seq(r.get("seq", null))
	var game_port := _port(r.get("game_port", null))
	var status_port := _port(r.get("status_port", null))
	if seq < 0 or game_port <= 0 or status_port <= 0:
		return {}
	var name_raw: Variant = r.get("world_name", "")
	var region_raw: Variant = r.get("region", "")
	if not (name_raw is String) or not (region_raw is String):
		return {}
	var world_name := _text(name_raw, ServerStatus.NAME_MAX_BYTES)
	if world_name != name_raw or region_of(region_raw) != region_raw:
		return {}
	var protocol := _count(r.get("protocol", null))
	var max_players := _count(r.get("max_players", null))
	if not _is_whole(r.get("protocol", null)) or not _is_whole(r.get("max_players", null)):
		return {}
	return {
		"alg": alg, "key": pk.hex_encode(), "world_id": world_id, "seq": seq, "game_port": game_port,
		"status_port": status_port, "world_name": world_name, "region": region_raw, "protocol": protocol,
		"max_players": max_players, "sig": sig, "public_key": pk,
		"fingerprint": HostKey.fingerprint(pk, alg),
	}

## True when a decoded entry (`decode_entry`) is signed by its own key.
static func verify_entry(e: Dictionary) -> bool:
	var pk: PackedByteArray = e.get("public_key", PackedByteArray())
	var sig: PackedByteArray = e.get("sig", PackedByteArray())
	return Ed25519.verify(pk, entry_bytes(e), sig)

## The wire form of a decoded entry: {entry, sig}.
static func entry_wire(e: Dictionary) -> Dictionary:
	var out := {}
	for f in ENTRY_FIELDS:
		out[f] = e[f]
	return { "entry": out, "sig": (e["sig"] as PackedByteArray).hex_encode() }

## A heartbeat body as the registry may use it (`decode_entry` of its signed entry), or {} when it is not one. An IP
## or address in the body is never looked at (the registry takes the connection's source).
static func decode_heartbeat(msg: Dictionary) -> Dictionary:
	if str(msg.get("type", "")) != "heartbeat":
		return {}
	return decode_entry(msg.get("entry", null), msg.get("sig", null))

## A list reply for `servers` (registry entries: {ip, signed entry fields, players}), at most MAX_LIST.
static func list_reply(servers: Array) -> Dictionary:
	var out: Array = []
	for s in servers.slice(0, MAX_LIST):
		var w := entry_wire(s.get("entry", s))
		w["ip"] = str(s["ip"])
		w["players"] = int(s.get("players", 0))
		out.append(w)
	return { "type": "list", "servers": out }

## A list (or gossip) message's servers as a reader may use them: entries with an IP literal and a well-formed signed
## entry (`decode_entry`, signature not yet checked), `players` clamped, duplicates (same IP and host key) dropped, at
## most MAX_LIST (a longer list is truncated, not trusted). Each is the decoded entry plus `ip` and `players`.
static func decode_list(msg: Dictionary, type: String = "list") -> Array:
	if str(msg.get("type", "")) != type or not (msg.get("servers", null) is Array):
		return []
	var out: Array = []
	var seen := {}
	for s in msg["servers"]:
		if out.size() >= MAX_LIST:
			break
		if not (s is Dictionary):
			continue
		var ip := str(s.get("ip", ""))
		if not ip.is_valid_ip_address() or ip.contains("%"):
			continue
		var e := decode_entry(s.get("entry", null), s.get("sig", null))
		if e.is_empty():
			continue
		var k := ip + "|" + str(e["key"])
		if seen.has(k):
			continue
		seen[k] = true
		e["ip"] = ip
		e["players"] = _count(s.get("players", 0))
		out.append(e)
	return out

## A gossip push (registry → registry): {type: "gossip", servers: [{ip, entry, sig}]}, at most GOSSIP_BATCH.
static func gossip(servers: Array) -> Dictionary:
	var out: Array = []
	for s in servers.slice(0, GOSSIP_BATCH):
		var w := entry_wire(s.get("entry", s))
		w["ip"] = str(s["ip"])
		out.append(w)
	return { "type": "gossip", "servers": out }

## Merge list answers from several registries (each `decode_list`'s output, signatures NOT yet checked): one entry per
## host key, the one with the highest sequence number, carrying
##   `candidates`: the other distinct signed entries for that key, highest sequence first (at most MAX_CANDIDATES),
##                 which the client falls back to when the chosen one's signature fails, so a registry that answers
##                 a real key with a huge sequence number and a junk signature cannot hide the real entry;
##   `ips`:        the addresses given for the key, at most MAX_IPS_PER_LIST from any one answer (so one registry
##                 cannot crowd out the others'), those given by the most answers first, then IPv4 before IPv6,
##                 then in text order, at most MAX_IPS; `ip` is the first.
## Keys are taken from the answers in turn (round robin), so one answer full of throwaway keys cannot push the others'
## past MAX_LIST. A copied entry announced from another address only adds an address, which the client's own signed
## status query then refuses; it can never replace the real one.
static func merge_lists(lists: Array) -> Array:
	var by_key := {}
	var votes := {}
	var order: Array = []
	var longest := 0
	for list in lists:
		longest = maxi(longest, (list as Array).size())
	for i in longest:
		for list in lists:
			if i >= (list as Array).size():
				continue
			var k := str(list[i]["key"])
			if not by_key.has(k):
				order.append(k)
				by_key[k] = []
				votes[k] = {}
	for list in lists:
		var given := {}
		for e in list:
			var k := str(e["key"])
			var mine: Array = given.get(k, [])
			var ip := str(e["ip"])
			if not mine.has(ip) and mine.size() < MAX_IPS_PER_LIST:
				mine.append(ip)
				given[k] = mine
				var v: Dictionary = votes[k]
				v[ip] = int(v.get(ip, 0)) + 1
			var cands: Array = by_key[k]
			var dup := false
			for c in cands:
				if int(c["seq"]) == int(e["seq"]) and c["sig"] == e["sig"]:
					dup = true
					break
			if not dup:
				cands.append(e)
	var out: Array = []
	for k in order.slice(0, MAX_LIST):
		var cands: Array = by_key[k]
		cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["seq"]) > int(b["seq"]))
		var e: Dictionary = (cands[0] as Dictionary).duplicate()
		var rest: Array = []
		for c in cands.slice(1, 1 + MAX_CANDIDATES):
			var cc: Dictionary = (c as Dictionary).duplicate()
			cc.erase("ip")
			rest.append(cc)
		e["candidates"] = rest
		var v: Dictionary = votes[k]
		var ips: Array = v.keys()
		ips.sort_custom(func(a: String, b: String) -> bool:
			if int(v[a]) != int(v[b]):
				return int(v[a]) > int(v[b])
			if NetAddress.is_v6(a) != NetAddress.is_v6(b):
				return not NetAddress.is_v6(a)
			return a < b)
		e["ips"] = ips.slice(0, MAX_IPS)
		e["ip"] = str(e["ips"][0])
		out.append(e)
	return out

static func entry_key(ip: String, game_port: int) -> String:
	return "%s|%d" % [ip, game_port]

## A region tag from untrusted input: one of REGIONS, else "".
static func region_of(raw: Variant) -> String:
	var r := str(raw).strip_edges().to_lower() if raw is String else ""
	return r if REGIONS.has(r) else ""

## A registry address (`NetAddress` rules) → {ok, host, port, family}; no port means DEFAULT_PORT (the registry's,
## not the game's).
static func parse_registry(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	var a := NetAddress.parse(text)
	if not bool(a["ok"]):
		return a
	if not _names_port(text):
		a["port"] = DEFAULT_PORT
	return a

## True when the address text carries its own port (`host:p`, `[v6]:p`; a bare IPv6 literal never does).
static func _names_port(text: String) -> bool:
	if text.begins_with("["):
		return text.contains("]:")
	return text.count(":") == 1

static func _port(v: Variant) -> int:
	if not (v is int or v is float) or not is_finite(float(v)) or float(v) != floorf(float(v)):
		return 0
	var p := int(v)
	return p if p >= 1 and p <= 65535 else 0

## A sequence number: a whole number in 0 .. 2^53 (JSON numbers are doubles), else -1.
static func _seq(v: Variant) -> int:
	if not _is_whole(v) or float(v) < 0.0 or float(v) > 9007199254740992.0:
		return -1
	return int(v)

static func _is_whole(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v)) and float(v) == floorf(float(v))

static func _count(v: Variant) -> int:
	if not (v is int or v is float) or not is_finite(float(v)):
		return 0
	return clampi(int(v), 0, 65535)

static func _text(v: Variant, max_bytes: int) -> String:
	if not (v is String):
		return ""
	var t := ServerStatus.clean_text(v)
	while t.to_utf8_buffer().size() > max_bytes:
		t = t.left(t.length() - 1)
	return t
