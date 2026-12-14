extends RefCounted
## Phase 230 — the client's copy of the progress deltas hosts signed for it, in `user://characters/<id>/deltas.json`.
## `current.json` names the character played last, whose deltas the client presents when it joins a world.

const ProgressDelta := preload("res://src/networking/progress_delta.gd")

const ROOT := "user://characters/"
const FILE := "deltas.json"
## Tests and the harness keep their deltas elsewhere.
static var root_override := ""

const MAX_KEPT := 512
## Deltas presented at one join: the newest that fit (a join packet is bounded by the codec).
const MAX_PRESENT := 64
const MAX_PRESENT_BYTES := 48000

## Keeps `delta` for its character; false when it is malformed, badly signed or issued to another key.
static func store(delta: Variant, own_fingerprint: String, root: String = "") -> bool:
	if ProgressDelta.verify(delta) != "" or str(delta["playerKey"]) != own_fingerprint:
		return false
	root = _root(root)
	var cid := _safe_id(str(delta["characterId"]))
	if cid == "":
		return false
	var list := load_for(cid, root)
	for d in list:
		if d["issuerKey"] == delta["issuerKey"] and int(d["sequence"]) == int(delta["sequence"]):
			return true
	list.append(delta)
	if list.size() > MAX_KEPT:
		list = list.slice(list.size() - MAX_KEPT)
	DirAccess.make_dir_recursive_absolute(root.path_join(cid))
	var f := FileAccess.open(root.path_join(cid).path_join(FILE), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(list))
	f.close()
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

## The deltas to present at a join: `character`'s (else the last played one's), newest first, bounded.
static func to_present(own_fingerprint: String, root: String = "", character: String = "") -> Array:
	root = _root(root)
	var cid := character
	if cid == "":   # no character chosen for this join: the last played one
		var path := root.path_join("current.json")
		if not FileAccess.file_exists(path):
			return []
		var cur: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not cur is Dictionary:
			return []
		cid = str(cur.get("character", ""))
	var list := load_for(cid, root)
	list.reverse()
	var out: Array = []
	var bytes := 0
	for d in list:
		if str(d["playerKey"]) != own_fingerprint:
			continue
		bytes += JSON.stringify(d).length()
		if out.size() >= MAX_PRESENT or bytes > MAX_PRESENT_BYTES:
			break
		out.append(d)
	return out

static func _safe_id(s: String) -> String:
	if s == "" or s.length() > 64:
		return ""
	for c in s:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "-" or c == "_"):
			return ""
	return s

static func _root(r: String) -> String:
	return r if r != "" else (root_override if root_override != "" else ROOT)
