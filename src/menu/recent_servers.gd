extends RefCounted
## Phase 223 — the servers the main menu's Join screen remembers, most recent first.
##
## `user://recent_servers.json` is `{"servers": [{"address", "friend", "last"}]}`. It is read back as
## untrusted input: an entry whose address (`NetAddress`, Phase 297) or friend code would not pass the Join form is dropped.
##
## Phase 299 — an entry also keeps `key`, the hex public key the host's hello named on the last join ("" before one).
## The Join screen asks a remembered address for an answer signed by that key (`ServerProbe` `expect_key`); one that
## answers signed by another key is flagged with `menu.join.key_changed` instead of its ping, so a server that changed
## machines (or an address now held by someone else) is never joined silently. An unsigned answer (a host past its
## signing budget, a few a second on the GDScript reference) is shown with its ping, neither trusted nor flagged.

const PlayerRegistry := preload("res://src/persistence/player_registry.gd")

const NetAddress := preload("res://src/networking/net_address.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const DEFAULT_PATH := "user://recent_servers.json"
const MAX_ENTRIES := 16   # Phase 364: every server logged into, up to 16
const ADDRESS_MAX := NetAddress.ADDRESS_MAX

## "" (no friend) or a well-formed friend code.
static func valid_friend(code: String) -> bool:
	return code == "" or PlayerRegistry.is_valid_friend_code(code)

static func load_list(path: String = DEFAULT_PATH) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var json := JSON.new()   # not JSON.parse_string: a corrupt file is untrusted input, not an engine error
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return []
	var parsed: Variant = json.data
	if not (parsed is Dictionary) or not ((parsed as Dictionary).get("servers", null) is Array):
		return []
	var out: Array = []
	for e in (parsed as Dictionary)["servers"]:
		if not (e is Dictionary):
			continue
		var addr := str(e.get("address", "")).strip_edges()
		var friend := str(e.get("friend", "")).strip_edges()
		if not NetAddress.valid(addr) or not valid_friend(friend):
			continue
		out.append({ "address": addr, "friend": friend, "last": int(e.get("last", 0)), "key": _key_of(e.get("key", "")) })
		if out.size() >= MAX_ENTRIES:
			break
	return out

## Put `address` (with `friend`) at the top of the list, dropping its older entry and the overflow.
static func remember(address: String, friend: String, path: String = DEFAULT_PATH, now: int = -1) -> Array:
	var list := load_list(path)
	if not NetAddress.valid(address) or not valid_friend(friend):
		return list
	var key := ""
	for e in list:
		if str(e["address"]) == address:
			key = str(e["key"])   # the key stays with the address until a join names another
	var kept: Array = [{ "address": address, "friend": friend,
		"last": now if now >= 0 else int(Time.get_unix_time_from_system()), "key": key }]
	for e in list:
		if str(e["address"]) != address and kept.size() < MAX_ENTRIES:
			kept.append(e)
	_write(path, kept)
	return kept

## Phase 299 — the host at `address` named `key` (hex) in its hello: remember it on that entry. Returns the list.
static func remember_key(address: String, key: String, path: String = DEFAULT_PATH) -> Array:
	var list := load_list(path)
	var k := _key_of(key)
	if k == "":
		return list
	for e in list:
		if str(e["address"]) == address:
			e["key"] = k
			_write(path, list)
	return list

## The remembered key's bytes, empty when none.
static func key_bytes(entry: Dictionary) -> PackedByteArray:
	return HostKey.hex_bytes(str(entry.get("key", "")), 32)

## True when a recent server with a remembered key gave a signed status answer that does not verify under it (another
## key). An unsigned answer (a host past its signing budget) proves nothing either way and is not flagged.
static func key_changed(entry: Dictionary, answer: Dictionary) -> bool:
	if key_bytes(entry).is_empty() or bool(answer.get("verified", false)):
		return false
	return bool((answer.get("status", {}) as Dictionary).get("signed", false))

static func _key_of(v: Variant) -> String:
	return HostKey.hex_bytes(v, 32).hex_encode() if v is String else ""

static func _write(path: String, list: Array) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "servers": list }))
		f.close()
