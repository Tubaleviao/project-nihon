extends RefCounted
## Phase 230 — the client's copy of the progress deltas hosts signed for it, in `user://characters/<id>/deltas.json`.
## `current.json` names the character played last, whose deltas the client presents when it joins a world.
##
## A character carries what it imported (#866): when a join presented character P's deltas and the host then signs a
## delta for character C, C records P as an origin (`origins.json`), and C's deltas are presented with its origins'
## (A to B to C keeps A's XP). The client cannot tell whether a host accepted what it presented, so an origin is
## recorded either way; every world decides by its own policy, and the importer's (issuer, sequence) ledger stops a
## delta from counting twice.

const ProgressDelta := preload("res://src/networking/progress_delta.gd")

const ROOT := "user://characters/"
const FILE := "deltas.json"
const ORIGINS := "origins.json"
## Tests and the harness keep their deltas elsewhere.
static var root_override := ""

const MAX_KEPT := 512
## Issuers kept per character. A character id is assigned by one world, so its own host is normally the only issuer;
## a hostile host that learned the id (from what a join presented) and signs with a fresh key per delta is refused
## past this cap, so it can neither push out nor crowd out the deltas already kept.
const MAX_ISSUERS := 4
## Characters kept on disk: a host names the character it signs for, so a hostile one could otherwise make a
## directory per delta. A new character past the cap is refused, never an old one dropped (with one identity per
## connection, a host needs a reconnect per character to fill it).
const MAX_CHARACTERS := 256
## Origins kept per character, and characters walked when presenting.
const MAX_ORIGINS := 16
const MAX_LINEAGE := 32
## Deltas presented at one join: the newest that fit (a join packet is bounded by the codec).
const MAX_PRESENT := 64
const MAX_PRESENT_BYTES := 48000

## The character whose deltas the last `to_present` call offered (in memory: one join at a time).
static var _presented_from := ""

## Keeps `delta` for its character; false when it is malformed, badly signed, issued to another key, names a
## character other than `own_character` (the one the host assigned us, when known) or would pass MAX_CHARACTERS.
## `current.json` is rewritten only for the character we play (`own_character`).
## Phase 364 — `profile`: the active character profile's id; the delta is kept in that profile's folder, whatever host
## character id it was issued to (every check above still applies), so a join presents the profile's deltas.
static func store(delta: Variant, own_fingerprint: String, root: String = "", own_character: String = "", profile: String = "") -> bool:
	if ProgressDelta.verify(delta) != "" or str(delta["playerKey"]) != own_fingerprint:
		return false
	root = _root(root)
	var cid := _safe_id(str(delta["characterId"]))
	if cid == "" or (own_character != "" and cid != own_character):
		return false
	if profile != "":
		cid = _safe_id(profile)
		if cid == "":
			return false
	var dir := root.path_join(cid)
	if not DirAccess.dir_exists_absolute(dir) and DirAccess.get_directories_at(root).size() >= MAX_CHARACTERS:
		return false
	var list := load_for(cid, root)
	for d in list:
		if d["issuerKey"] == delta["issuerKey"] and int(d["sequence"]) == int(delta["sequence"]):
			return true
	var issuers := {}
	for d in list:
		issuers[d["issuerKey"]] = true
	if not issuers.has(delta["issuerKey"]) and issuers.size() >= MAX_ISSUERS:
		return false
	list.append(delta)
	if list.size() > MAX_KEPT:
		# #866 review: the oldest delta of the issuer holding the most goes, so one host's flood never pushes out
		# another's (a host chooses the character id it signs for, and may know ours from what a join presented).
		var count := {}
		for d in list:
			count[d["issuerKey"]] = int(count.get(d["issuerKey"], 0)) + 1
		var top: Variant = null
		for k in count:
			if top == null or int(count[k]) > int(count[top]):
				top = k
		for i in list.size():
			if list[i]["issuerKey"] == top:
				list.remove_at(i)
				break
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join(FILE), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(list))
	f.close()
	if _presented_from != "" and _presented_from != cid:
		_add_origin(cid, _presented_from, root)
	if own_character != "":
		var cur := FileAccess.open(root.path_join("current.json"), FileAccess.WRITE)
		if cur != null:
			cur.store_string(JSON.stringify({ "character": cid }))
			cur.close()
	return true

static func load_for(cid: String, root: String = "") -> Array:
	root = _root(root)
	cid = _safe_id(cid)
	var path := root.path_join(cid).path_join(FILE)
	if cid == "" or not FileAccess.file_exists(path):
		return []
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var out: Array = []
	if data is Array:
		for d in data:
			if ProgressDelta.well_formed(d):
				out.append(d)
	return out

## The characters `cid` imported from, as recorded (the first MAX_ORIGINS: a character rarely comes from more).
static func origins_of(cid: String, root: String = "") -> Array:
	root = _root(root)
	cid = _safe_id(cid)
	var path := root.path_join(cid).path_join(ORIGINS)
	if cid == "" or not FileAccess.file_exists(path):
		return []
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var out: Array = []
	if data is Array:
		for o in data:
			if o is String and _safe_id(o) != "" and not o in out and out.size() < MAX_ORIGINS:
				out.append(o)
	return out

## The deltas to present at a join: `character`'s (else the last played one's), then its origins', newest first, bounded.
static func to_present(own_fingerprint: String, root: String = "", character: String = "") -> Array:
	root = _root(root)
	_presented_from = ""
	var cid := character
	if cid == "":   # no character chosen for this join: the last played one
		var path := root.path_join("current.json")
		if not FileAccess.file_exists(path):
			return []
		var cur: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not cur is Dictionary:
			return []
		cid = str(cur.get("character", ""))
	cid = _safe_id(cid)
	if cid == "":
		return []
	var out: Array = []
	var bytes := 0
	var queue: Array = [cid]
	var seen := {}
	var full := false
	while not full and not queue.is_empty() and seen.size() < MAX_LINEAGE:
		var c: String = queue.pop_front()
		if seen.has(c):
			continue
		seen[c] = true
		for d in _round_robin(load_for(c, root)):
			if str(d["playerKey"]) != own_fingerprint:
				continue
			bytes += JSON.stringify(d).length()
			if out.size() >= MAX_PRESENT or bytes > MAX_PRESENT_BYTES:
				full = true
				break
			out.append(d)
		queue.append_array(origins_of(c, root))
	if not out.is_empty():
		_presented_from = cid
	return out

## `list` (oldest first) newest first, one issuer at a time in turn, so one issuer's many deltas cannot crowd out the
## others' from the MAX_PRESENT a join may carry.
static func _round_robin(list: Array) -> Array:
	var by_issuer := {}
	for i in range(list.size() - 1, -1, -1):
		var k: Variant = list[i]["issuerKey"]
		if not by_issuer.has(k):
			by_issuer[k] = []
		by_issuer[k].append(list[i])
	var out: Array = []
	var depth := 0
	while out.size() < list.size():
		for k in by_issuer:
			if depth < (by_issuer[k] as Array).size():
				out.append(by_issuer[k][depth])
		depth += 1
	return out

## Phase 364 review — client: a joined host assigned the active profile `profile_id` its character `character_id`
## (once per connection, on a pinned link). Deltas that host signed before profiles were kept under that id
## (`<root>/<character_id>/deltas.json`); unless the folder is a profile's own, it becomes an origin of the profile, so
## a join with the profile presents them from then on (MAX_ORIGINS still bounds it). True when it was recorded.
static func adopt_origin(profile_id: String, character_id: String, root: String = "") -> bool:
	root = _root(root)
	var pid := _safe_id(profile_id)
	var cid := _safe_id(character_id)
	if pid == "" or cid == "" or pid == cid or not DirAccess.dir_exists_absolute(root.path_join(pid)):
		return false
	if not FileAccess.file_exists(root.path_join(cid).path_join(FILE)) or FileAccess.file_exists(root.path_join(cid).path_join("profile.json")):
		return false
	var before := origins_of(pid, root)
	_add_origin(pid, cid, root)
	return not cid in before and cid in origins_of(pid, root)

static func _add_origin(cid: String, origin: String, root: String) -> void:
	var list := origins_of(cid, root)
	if origin in list or list.size() >= MAX_ORIGINS:
		return
	list.append(origin)
	var f := FileAccess.open(root.path_join(cid).path_join(ORIGINS), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(list))
		f.close()

static func _safe_id(s: String) -> String:
	if s == "" or s.length() > 64:
		return ""
	for c in s:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "-" or c == "_"):
			return ""
	return s

static func _root(r: String) -> String:
	return r if r != "" else (root_override if root_override != "" else ROOT)
