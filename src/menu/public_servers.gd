extends RefCounted
## Phase 298 — the Join screen's "Public servers" tab, without the UI: the list fetched from the registries, each
## server's own status answer (queried by this client, never taken from the registry), the disk cache, and the rows
## as shown after sort and filter.
##
## The list is cached on disk (`user://server_list.json`) and shown at once on the next open while a fresh fetch
## runs. The cache is read back as untrusted input (`RegistryWire.decode_list`). Status queries go out at most
## PARALLEL at a time, each given up after QUERY_TIMEOUT_MS. A host listed on both IPv4 and IPv6 answers with one
## `instance` and is shown once (on IPv4, which needs no scope).
##
## Phase 299 — the answers of every registry are merged by host key (`RegistryWire.merge_lists`); a host listed on both
## families is one key, so one row. A signed entry is used only once its signature verifies under its own key (at most
## VERIFY_PER_POLL a frame, VERIFY_PER_POLL_GD on the GDScript reference), and a row is joinable only once this client's
## own status query to the address the entry signs came back signed by that key over the query's nonce. The row shows
## the key's short fingerprint. If no registry answers, the cached list stays (and the LAN list beside it).
##
## Phase 392 — every signed entry of a key names its own address and ports. They are tried in turn, newest first: one
## whose signature fails, or whose address does not answer for the key, gives way to the next, so junk entries for a
## server's key hide nothing.

const I18n := preload("res://src/core/i18n.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
const ServerProbe := preload("res://src/networking/server_probe.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const RegistryWire := preload("res://src/networking/registry_wire.gd")
const RegistryClient := preload("res://src/networking/registry_client.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const NativeLoader := preload("res://src/core/native_loader.gd")

const DEFAULT_CACHE_PATH := "user://server_list.json"
const PARALLEL := 16
## On the GDScript Ed25519 (one verify a frame) fewer queries are in flight, so answers are checked before they time out.
const PARALLEL_GD := 4
const QUERY_TIMEOUT_MS := 2000
## While the tab shows, the list is fetched again this often.
const REFRESH_MS := 15000
const SORT_PING := "ping"
const SORT_PLAYERS := "players"
const VERIFY_PER_POLL := 32
const VERIFY_PER_POLL_GD := 1

var cache_path: String = DEFAULT_CACHE_PATH
var refresh_ms: int = REFRESH_MS
var registries: Array = []
## The merged entries (`RegistryWire.merge_lists`), keyed by host key (`key`, hex).
var entries: Array = []
## host key → {rtt_ms, status, ip, at, entry}: a signed answer this client verified, and the signed entry it was for
var answers: Dictionary = {}
## "<host key>|<seq>" → true once the entry's signature verified, false once it failed
var entry_checked: Dictionary = {}
## host key → index into its `signed` entries of the one checked and asked now
var _attempt: Dictionary = {}
## "" or a catalog key: what the tab says above the list.
var notice: String = ""
var fetching: bool = false
var _client := RegistryClient.new()
var _probe: ServerProbe = null
var _queue: Array = []
## entry key → sent at (ms)
var _inflight: Dictionary = {}
var _fetched: Array = []
var _fetch_ok: bool = false
var _next_fetch_ms: int = 0

## Start: the cached list at once, then a fetch. Returns false when the status socket would not open.
func open(now_ms: int = Time.get_ticks_msec()) -> bool:
	close()
	entries = RegistryWire.merge_lists([load_cache(cache_path)], RegistryWire.MAX_SIGNED)
	_probe = ServerProbe.new()
	if _probe.open() != OK:
		_probe = null
		notice = "menu.public.error_socket"
		return false
	_queue_all()
	refresh(now_ms)
	return true

func close() -> void:
	_client.cancel()
	if _probe != null:
		_probe.close()
		_probe = null
	_queue.clear()
	_inflight.clear()
	fetching = false

func is_open() -> bool:
	return _probe != null

## Ask the registries again (also on a timer while open).
func refresh(now_ms: int = Time.get_ticks_msec()) -> void:
	_next_fetch_ms = now_ms + refresh_ms
	if registries.is_empty():
		notice = "menu.public.no_registries"
		return
	if _client.busy():
		return
	_fetched.clear()
	_fetch_ok = false
	fetching = _client.fetch_lists(registries, now_ms) > 0
	notice = "menu.public.fetching" if fetching else "menu.public.no_registries"

## Advance the fetch and the status queries. True when the rows may have changed.
func poll(now_ms: int = Time.get_ticks_msec()) -> bool:
	if _probe == null:
		return false
	var changed := false
	if now_ms >= _next_fetch_ms:
		refresh(now_ms)
	for r in _client.poll(now_ms):
		if bool(r["ok"]) and str(r["message"].get("type", "")) == "list":
			_fetch_ok = true
			_fetched.append(RegistryWire.decode_list(r["message"]))
	if fetching and not _client.busy():
		fetching = false
		changed = true
		if _fetch_ok:
			apply_list(RegistryWire.merge_lists(_fetched))
			save_cache(cache_path, entries, entry_checked)
		else:
			notice = "menu.public.error_fetch"
			_attempt.clear()   # every registry down: the cached list's servers are asked again, from their first entry
			_queue_all(now_ms)
	for k in _inflight.keys():
		if now_ms - int(_inflight[k]) > QUERY_TIMEOUT_MS:
			_inflight.erase(k)
			_next_address(str(k))
	var native := NativeLoader.use_native(Ed25519.NATIVE, "verify")
	var budget := VERIFY_PER_POLL if native else VERIFY_PER_POLL_GD
	var parallel := PARALLEL if native else PARALLEL_GD
	var deferred: Array = []
	while _inflight.size() < parallel and not _queue.is_empty():
		var e: Dictionary = _queue.pop_front()
		var key := str(e["key"])
		var s := candidate(e)
		if s.is_empty() or _inflight.has(key):
			continue
		if not entry_checked.has(check_key(s)):
			if budget <= 0:
				deferred.append(e)
				continue
			budget -= 1
			entry_checked[check_key(s)] = RegistryWire.verify_entry(s)
		if not entry_ok(s):
			_attempt[key] = int(_attempt.get(key, 0)) + 1   # forged or altered: never asked, never shown
			deferred.append(e)   # the key's next signed entry, on the next pass
			continue
		if _probe.query_ip(str(s["address"]), int(s["status_port"]), "pub:" + key, now_ms, s["public_key"]):
			_inflight[key] = now_ms
	_queue = deferred + _queue
	for ans in _probe.poll(now_ms):
		if not bool(ans.get("verified", false)):
			continue   # not (yet) signed for the key: the query stays open, and its timeout moves to the next address
		var key := str(ans["key"]).trim_prefix("pub:")
		# A refused answer (another game port, a late one from an earlier address) leaves the query to its timeout, which
		# moves on to the key's next entry.
		if apply_answer(key, ans):
			_inflight.erase(key)
			changed = true
	return changed

static func check_key(e: Dictionary) -> String:
	return "%s|%d|%s|%s" % [str(e["key"]), int(e["seq"]), RegistryWire.entry_bytes(e).hex_encode().sha256_text(), (e["sig"] as PackedByteArray).hex_encode()]

## The signed entry of `e` tried now, {} once every one failed or stayed silent.
func candidate(e: Dictionary) -> Dictionary:
	var signed: Array = e.get("signed", [e])
	var i := int(_attempt.get(str(e["key"]), 0))
	return signed[i] if i < signed.size() else {}

## The signed entry of `e` its row shows: the one that answered, else the first that verified, {} when none has.
func shown(e: Dictionary) -> Dictionary:
	var ans: Dictionary = answers.get(str(e["key"]), {})
	if not ans.is_empty():
		return ans["entry"]
	for s: Dictionary in e.get("signed", [e]):
		if entry_ok(s):
			return s
	return {}

## The asked address of `key` did not answer for it: queue its next signed entry, if any.
func _next_address(key: String) -> void:
	for e in entries:
		if str(e["key"]) == key:
			_attempt[key] = int(_attempt.get(key, 0)) + 1
			if not candidate(e).is_empty():
				_queue.append(e)
			return

## True when the signed entry `e`'s signature has been checked and holds (the rows show no other).
func entry_ok(e: Dictionary) -> bool:
	return bool(entry_checked.get(check_key(e), false))

## A fresh list (merged by host key) replaces the old one; answers of keys no longer listed go, and every server is
## asked again.
func apply_list(list: Array) -> void:
	entries = list
	var keep := {}
	for e in entries:
		keep[str(e["key"])] = true
	for k in answers.keys():
		if not keep.has(k):
			answers.erase(k)
	_attempt.clear()
	notice = "" if not entries.is_empty() else "menu.public.none"
	_queue_all()

## A status answer for the entry of host key `key`. Counted only when it is signed by that key over this client's
## query (`verified`), came from the address asked and names the entry's game port.
func apply_answer(key: String, ans: Dictionary) -> bool:
	for e in entries:
		if str(e["key"]) == key:
			var st: Dictionary = ans["status"]
			var s := candidate(e)
			if s.is_empty() or not bool(ans.get("verified", false)) or not entry_ok(s):
				return false
			if NetAddress.canonical_ip(str(ans["ip"])) != str(s["address"]) or int(st["game_port"]) != int(s["game_port"]):
				return false
			answers[key] = { "rtt_ms": int(ans["rtt_ms"]), "status": st, "ip": str(s["address"]), "at": int(ans.get("at", 0)), "entry": s }
			return true
	return false

## Queue the status queries: servers with no answer, in random order (so a long list of silent entries a registry
## puts first cannot keep real servers from ever being asked), then those whose answer is older than a refresh.
func _queue_all(now_ms: int = Time.get_ticks_msec()) -> void:
	var fresh: Array = []
	var stale: Array = []
	for e in entries:
		var a: Dictionary = answers.get(str(e["key"]), {})
		if a.is_empty():
			fresh.append(e)
		elif now_ms - int(a.get("at", 0)) >= refresh_ms:
			stale.append(e)
	fresh.shuffle()
	_queue = fresh + stale
	_inflight.clear()

# ---------------------------------------------------------------------------
# Rows
# ---------------------------------------------------------------------------

## The rows as shown: [{key, name, region, players, max_players, ping, version, joinable, full, address, answered,
## fingerprint}], one per host key whose entry verified, filtered by `filter` (in the name or the region's label, any
## case) and `hide_full`, sorted by SORT_PING (unanswered last) or SORT_PLAYERS (most first). Names are the host's
## text, shown as given.
func rows(filter: String = "", hide_full: bool = false, sort_by: String = SORT_PING) -> Array:
	var out: Array = []
	for e in entries:
		var signed := shown(e)
		if signed.is_empty():
			continue
		var key := str(e["key"])
		var r := row_of(signed, answers.get(key, {}))
		r["key"] = key
		out.append(r)
	var want := filter.strip_edges().to_lower()
	var kept: Array = []
	for r in out:
		if hide_full and bool(r["full"]):
			continue
		if want != "" and not str(r["name"]).to_lower().contains(want) and not str(r["region_label"]).to_lower().contains(want):
			continue
		kept.append(r)
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if sort_by == SORT_PLAYERS and int(a["players"]) != int(b["players"]):
			return int(a["players"]) > int(b["players"])
		var pa := int(a["ping"]) if bool(a["answered"]) else 1 << 30
		var pb := int(b["ping"]) if bool(b["answered"]) else 1 << 30
		if pa != pb:
			return pa < pb
		return str(a["name"]) < str(b["name"]))
	return kept

## One row from a registry entry and this client's own status answer (`ans`, {} while none arrived). Before an
## answer the registry's counts are shown and the ping is unknown.
static func row_of(e: Dictionary, ans: Dictionary) -> Dictionary:
	var answered := not ans.is_empty()
	var st: Dictionary = ans.get("status", {}) if answered else {}
	# The signed entry carries the full name; the status answer's is cut to ServerStatus.STATUS_NAME_BYTES.
	var name := str(e["world_name"])
	if name == "":
		name = I18n.t("menu.join.lan_unnamed")
	var protocol := int(st.get("protocol", -1))
	var players := int(st.get("players", e.get("players", 0)))
	var max_players := int(st.get("max_players", e["max_players"]))
	var region := str(e["region"])
	return {
		"ip": str(e["address"]),
		"name": name,
		"region": region,
		"region_label": I18n.t("menu.region." + (region if region != "" else "none")),
		"players": players,
		"max_players": max_players,
		"ping": int(ans.get("rtt_ms", -1)),
		"version": str(st.get("game_version", "")),
		# Joinable only once this client heard the server itself, on this protocol: a registry's word alone never
		# sends a player to an address.
		"joinable": answered and ServerStatus.protocol_refusal(ServerStatus.PROTOCOL_VERSION, protocol) == "",
		"refusal": "menu.public.no_answer" if not answered else ServerStatus.protocol_refusal(ServerStatus.PROTOCOL_VERSION, protocol),
		"full": max_players > 0 and players >= max_players,
		"address": NetAddress.format(str(e["address"]), int(e["game_port"])),
		"answered": answered,
		"fingerprint": HostKey.short_fingerprint(str(e.get("fingerprint", ""))),
		"host_key": str(e.get("key", "")),
	}

## The texts of one row's columns, in the active locale: {name, region, players, ping, version}.
static func row_texts(r: Dictionary) -> Dictionary:
	return {
		"name": str(r["name"]),
		"region": str(r["region_label"]),
		"players": I18n.t("menu.public.players_value", [I18n.number(int(r["players"])), I18n.number(int(r["max_players"]))]),
		"ping": I18n.t("menu.join.ping", [I18n.number(int(r["ping"]))]) if bool(r["answered"]) else I18n.t("menu.public.ping_unknown"),
		"version": str(r["version"]) if bool(r["joinable"]) or not bool(r["answered"]) else I18n.t("menu.public.other_version"),
		"fingerprint": I18n.t("menu.public.fingerprint", [str(r.get("fingerprint", ""))]),
	}

# ---------------------------------------------------------------------------
# Cache
# ---------------------------------------------------------------------------

## The cached servers (`RegistryWire.decode_list`: untrusted, signatures checked again before use): every distinct
## signed entry, since the list is saved before its signatures are checked.
static func load_cache(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		return []
	return RegistryWire.decode_list({ "type": "list", "servers": (json.data as Dictionary).get("servers", []) }, "list", true)

## Save merged entries, every signed one that has not failed its check (`checked`: `entry_checked`), each key's first
## before any key's next, so `load_cache` + `merge_lists` restores them.
static func save_cache(path: String, list: Array, checked: Dictionary = {}) -> void:
	var flat: Array = []
	for i in RegistryWire.MAX_SIGNED:
		for e in list:
			var signed: Array = e.get("signed", [e])
			if i < signed.size() and bool(checked.get(check_key(signed[i]), true)):
				flat.append((signed[i] as Dictionary).merged({ "players": int(signed[i].get("players", 0)) }, true))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(RegistryWire.list_reply(flat.slice(0, RegistryWire.MAX_LIST))))
	f.close()
