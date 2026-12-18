extends RefCounted
## Phase 230 — the host's side of portable characters: issues signed progress deltas for the skill XP a character
## gained here, and imports the deltas a joining client presents (`CharacterImport` decides which count).
##
## XP gained here = the record's XP now minus the baseline kept at the last delta; XP this host imported is added to
## the baseline too, so it is never issued back out as if earned here (which would count it twice on the way home).
## A delta goes to the client at every autosave and at shutdown (`issue_all`). The issuer state (sequence and
## baselines per player key) and the import ledger live in `portability.json` beside the host's save.

const Diag := preload("res://src/core/diag.gd")
const ProgressDelta := preload("res://src/networking/progress_delta.gd")
const CharacterImport := preload("res://src/networking/character_import.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const FILE := "portability.json"
## Newest deltas one join may present, so a join packet stays inside the codec's inflate limit.
const MAX_STATE_PLAYERS := 4096

var host_key: Dictionary = {}
var importer: CharacterImport
var dir := ""
## { player key: { "seq": int, "base": { character id: { skill: xp } } } }
var _issuer := {}
## { peer: [deltas, bytes] } presented at join, applied once the peer is bound to a player.
var _pending := {}

## Phase 364 — `own_worlds`: a listen host on a menu world, whose `key` carries that world's own id and whose state
## lives in the world's folder (`save_dir`); `legacy_dir` is read once when that folder has no state yet (the shared
## `user://` file a menu world kept before), so its ledger still stops a delta from counting twice.
func _init(key: Dictionary, policy: String, trusted: Array, save_dir: String, own_worlds: bool = false, legacy_dir: String = "") -> void:
	host_key = key
	dir = save_dir
	importer = CharacterImport.new(str(key.get("fingerprint", "")), policy, trusted)
	importer.own_world_id = str(key.get("world_id", ""))
	importer.key_world_id = str(key.get("key_world_id", key.get("world_id", "")))   # Phase 364 review
	importer.own_worlds = own_worlds
	_load(legacy_dir)

func note_presented(peer: int, deltas: Variant, bytes: int) -> void:
	if deltas is Array and not (deltas as Array).is_empty():
		_pending[peer] = [deltas, bytes]

func forget(peer: int) -> void:
	_pending.erase(peer)

## The peer is bound to `pid` under join key `fp`: import what it presented, and start the baseline.
## `local`: the listen host's own player (`on_local_bound`); a connected peer never is.
func on_joined(registry: Object, peer: int, pid: String, fp: String, local: bool = false) -> Dictionary:
	var result := { "reason": "", "xp": {}, "applied": 0, "refused": [] }
	if fp == "" or pid == "":
		_pending.erase(peer)
		return result
	var st := _state(fp)
	if not (st["base"] as Dictionary).has(pid):
		st["base"][pid] = _xp_of(registry, pid)
	if _pending.has(peer):
		var p: Array = _pending[peer]
		_pending.erase(peer)
		result = importer.evaluate(fp, p[0], int(p[1]), int(Time.get_unix_time_from_system()), local)
		if int(result["applied"]) > 0:
			CharacterImport.apply_to(registry, pid, result)
			for s in result["xp"]:
				st["base"][pid][s] = int(st["base"][pid].get(s, 0)) + int(result["xp"][s])
			Diag.warn("[Portability] imported %d progress delta(s) for %s" % [int(result["applied"]), pid.left(8)])
		_save()
	return result

## Phase 364 — a listen host's own player (no connection) entered `pid` under its player key `fp`, presenting its
## profile's deltas. A character this state has not seen starts from a zero baseline (unlike a peer's): everything in
## its record was earned in this world or imported (which joins the baseline), so its first delta carries it to the
## player's other worlds.
func on_local_bound(registry: Object, pid: String, fp: String, deltas: Array) -> Dictionary:
	if fp == "" or pid == "":
		return { "reason": "", "xp": {}, "applied": 0, "refused": [] }
	var st := _state(fp)
	if not (st["base"] as Dictionary).has(pid):
		st["base"][pid] = {}
	note_presented(0, deltas, JSON.stringify(deltas).length())
	return on_joined(registry, 0, pid, fp, true)

## The delta for what `pid` gained since the last one; {} when it gained nothing.
func issue(registry: Object, pid: String, fp: String) -> Dictionary:
	if fp == "" or host_key.is_empty() or (host_key.get("seed", PackedByteArray()) as PackedByteArray).is_empty():
		return {}
	var st := _state(fp)
	var now := _xp_of(registry, pid)
	var base: Dictionary = st["base"].get(pid, {})
	var gained := {}
	for s in now:
		var g := int(now[s]) - int(base.get(s, 0))
		if g > 0:
			gained[s] = g
	if gained.is_empty():
		return {}
	var d := ProgressDelta.make(host_key, fp, pid, gained, int(st["seq"]))
	st["seq"] = int(st["seq"]) + 1
	st["base"][pid] = now
	_save()
	return d

## Signs and sends every keyed remote player's new skill XP over slice `sl` (autosave and shutdown).
func issue_all(sl: Node) -> void:
	if sl._role != sl.Role.HOST or sl.player_registry == null:
		return
	for peer in sl.connected_peers():
		var pid: String = sl.get_player_id(int(peer))
		var fp: String = sl._m2.join_auth.fingerprint_of(int(peer))
		if pid == "" or fp == "" or sl._is_local_peer(int(peer)):
			continue
		var d := issue(sl.player_registry, pid, fp)
		if not d.is_empty():
			sl._deliver(int(peer), { "type": "progress_delta", "delta": d })

static func _xp_of(registry: Object, pid: String) -> Dictionary:
	var raw: Variant = registry.get_record(pid).get("skill_xp", {})
	var out := {}
	if raw is Dictionary:
		for k in raw:
			out[str(k)] = int(raw[k])
	return out

func _state(fp: String) -> Dictionary:
	if not _issuer.has(fp):
		while _issuer.size() >= MAX_STATE_PLAYERS:
			_issuer.erase(_issuer.keys()[0])   # the oldest key, never everyone's sequences at once
		# #866 review: importers keep a sequence watermark, so a key whose state was evicted must not number from 0
		# again; a fresh state starts at the clock in seconds, past any number an earlier state used (deltas go out at
		# autosave, far fewer than one a second; `ProgressDelta` takes sequences under 1e12).
		_issuer[fp] = { "seq": int(Time.get_unix_time_from_system()), "base": {} }
	return _issuer[fp]

func _path() -> String:
	return dir.path_join(FILE)

func _save() -> void:
	if dir == "":
		return
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(_path() + ".tmp", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({ "issuer": _issuer, "import": importer.to_save() }))
	f.close()
	DirAccess.rename_absolute(_path() + ".tmp", _path())

func _load(legacy_dir: String = "") -> void:
	var path := _path()
	if dir != "" and not FileAccess.file_exists(path) and legacy_dir != "":
		path = legacy_dir.path_join(FILE)
	if dir == "" or not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary:
		return
	var iss: Variant = data.get("issuer", {})
	if iss is Dictionary:
		for fp in iss:
			var e: Variant = iss[fp]
			if fp is String and e is Dictionary and e.get("seq") is float and e.get("base") is Dictionary:
				var base := {}
				for pid in e["base"]:
					if pid is String and e["base"][pid] is Dictionary:
						var b := {}
						for s in e["base"][pid]:
							if s is String and e["base"][pid][s] is float:
								b[s] = int(e["base"][pid][s])
						base[pid] = b
				_issuer[fp] = { "seq": int(e["seq"]), "base": base }
	importer.load_save(data.get("import", {}))
