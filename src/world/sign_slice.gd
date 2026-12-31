extends Node
## Phase 351 — the host's signs: who owns each placed `sign` station and what is written on it. A sign is the
## placer's, or their clan's when placed in clan build mode (as a chest is, Phase 208). Only an owner writes;
## everyone may read. Every refusal is a code in REASONS (`sign.refused.<code>`).

const SignRules := preload("res://src/world/sign_rules.gd")
const ChestRules := preload("res://src/world/chest_rules.gd")

const REASONS := ["no_sign", "not_owner", "far", "too_long", "rate", "muted", "not_admin"]
const MAX_SIGNS := 4096
## Players whose edit times are remembered.
const MAX_EDITORS := 1024

var clans: Object = null
## `(pid) -> Vector3 or null` — where the host knows a player stands.
var position_of: Callable = Callable()
## `(station_id) -> Vector3 or null`.
var sign_pos: Callable = Callable()
## `(pid) -> bool` — muted players do not write.
var muted: Callable = Callable()
var mono_sec: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var _signs: Dictionary = {}    # station id -> { kind, owner, text }
var _edits: Dictionary = {}    # pid -> [times of accepted edits in the last minute]

func has(id: String) -> bool:
	return _signs.has(id)

func ids() -> Array:
	return _signs.keys()

func text_of(id: String) -> String:
	return str((_signs.get(id, {}) as Dictionary).get("text", ""))

func _clan_of(pid: String) -> String:
	return str(clans.clan_of(pid)) if clans != null else ""

## A placed sign belongs to `pid`, or to their clan (`clan_mode`).
func register(id: String, pid: String, clan_mode: bool = false) -> bool:
	if pid == "" or id == "" or _signs.has(id) or _signs.size() >= MAX_SIGNS:
		return false
	var clan := _clan_of(pid) if clan_mode else ""
	_signs[id] = { "kind": "clan" if clan != "" else "private", "owner": clan if clan != "" else pid, "text": "" }
	return true

## The sign left the world, and its text with it.
func forget(id: String) -> void:
	_signs.erase(id)

func is_owner(pid: String, id: String) -> bool:
	var s: Dictionary = _signs.get(id, {})
	if s.is_empty() or pid == "":
		return false
	if str(s["kind"]) == "clan":
		return _clan_of(pid) == str(s["owner"])
	return str(s["owner"]) == pid

## "" when `pid` may take the sign down: its owner; for a clan's, a member whose role takes clan things down.
func pickup_refusal(pid: String, id: String) -> String:
	var s: Dictionary = _signs.get(id, {})
	if s.is_empty():
		return "no_station"
	if not is_owner(pid, id):
		return "not_owner"
	if str(s["kind"]) == "clan" and not bool(clans.may(pid, ChestRules.clan_pickup())):
		return "clan_role"
	return ""

## Write `text` on the sign `id`. "" when done.
func set_text(pid: String, id: String, text: String) -> String:
	if not _signs.has(id):
		return "no_sign"
	if not is_owner(pid, id):
		return "not_owner"
	var here: Variant = position_of.call(pid) if position_of.is_valid() else null
	var at: Variant = sign_pos.call(id) if sign_pos.is_valid() else null
	if not (here is Vector3 and at is Vector3) or (here as Vector3).distance_to(at) > float(SignRules.rules()["reachMetres"]):
		return "far"
	if muted.is_valid() and bool(muted.call(pid)):
		return "muted"
	var p := SignRules.prepare(text)
	if not bool(p["ok"]):
		return "too_long"
	if not _take_edit(pid):
		return "rate"
	_signs[id]["text"] = p["text"]
	return ""

## An admin's clear (the caller has checked the admin, and logs it). The text that was there, or null.
func clear(id: String) -> Variant:
	if not _signs.has(id) or str(_signs[id]["text"]) == "":
		return null
	var was := str(_signs[id]["text"])
	_signs[id]["text"] = ""
	return was

func _take_edit(pid: String) -> bool:
	var now := float(mono_sec.call())
	var kept: Array = (_edits.get(pid, []) as Array).filter(func(t: float) -> bool: return now - t < 60.0 and t <= now)
	if kept.size() >= int(SignRules.rules()["editsPerMinute"]):
		_edits[pid] = kept
		return false
	kept.append(now)
	if not _edits.has(pid) and _edits.size() >= MAX_EDITORS:
		_edits.erase(_edits.keys()[0])
	_edits[pid] = kept
	return true

## A disbanded clan's signs go to its last member.
func clan_disbanded(clan_id: String, heir: String) -> void:
	for s: Dictionary in _signs.values():
		if str(s["kind"]) == "clan" and str(s["owner"]) == clan_id:
			s["kind"] = "private"
			s["owner"] = heir

## A deleted character's own signs stay readable and become nobody's.
func release_owner(pid: String) -> void:
	for s: Dictionary in _signs.values():
		if str(s["kind"]) == "private" and str(s["owner"]) == pid:
			s["owner"] = ""

func to_data() -> Dictionary:
	return _signs.duplicate(true)

## Load the saved signs whose station still stands (`exists`); malformed entries are dropped, texts clipped.
func from_data(data: Variant, exists: Callable = Callable()) -> void:
	_signs.clear()
	if not (data is Dictionary):
		return
	for id: Variant in data:
		var s: Variant = data[id]
		if _signs.size() >= MAX_SIGNS:
			break
		if not (id is String and s is Dictionary) or (exists.is_valid() and not bool(exists.call(id))):
			continue
		_signs[id] = { "kind": "clan" if str(s.get("kind", "")) == "clan" else "private",
				"owner": str(s.get("owner", "")).left(64), "text": SignRules.clip(str(s.get("text", ""))) }
