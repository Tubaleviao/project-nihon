extends RefCounted
const Deeds := preload("res://src/character/deeds.gd")
## Pure sanitizers for fields of a saved or synced player record, moved out of `PlayerRegistry` (Phase 207
## review: the registry is at the source line cap).

## Most waystones one player may be attuned to.
const MAX_WAYSTONES := 256

## A saved or synced attunement list as sorted unique non-empty strings, at most `MAX_WAYSTONES`.
static func sanitize_waystones(raw: Variant) -> Array:
	var seen := {}
	if raw is Array:
		for v in raw:
			if v is String and v != "" and v.length() <= 64:
				seen[v] = true
	var out: Array = seen.keys()
	out.sort()
	return out.slice(0, MAX_WAYSTONES)

## Phase 336 — the most friends one character keeps.
const MAX_FRIENDS := 200

## Phase 336 — the player record's schema. 1 (or no `record_version`) is every record from before the friends list;
## 2 adds `friends` (player ids) and `last_seen` (unix seconds of the last disconnect, 0 = never); 3 (Phase 342) adds
## `deeds`, what exploring, sailing, trading and leading were already paid for.
const RECORD_VERSION := 3

## Phase 336 — read a saved player record forward to `RECORD_VERSION`: a version-1 record has no friends and was never
## seen leaving. Returns a copy; the input is not changed.
static func migrate_record(data: Dictionary) -> Dictionary:
	var out := data.duplicate(true)
	var raw_version: Variant = out.get("record_version", 1)
	var version := int(raw_version) if (raw_version is int or raw_version is float) else 1
	if version < 2:
		out["friends"] = []
		out["last_seen"] = 0.0
	out["deeds"] = Deeds.sanitize(out.get("deeds", {})) if version >= 3 else {}
	out["record_version"] = RECORD_VERSION
	out["friends"] = sanitize_friends(out.get("friends", []), str(out.get("player_id", "")))
	var seen: Variant = out.get("last_seen", 0.0)
	out["last_seen"] = maxf(0.0, float(seen)) if (seen is int or seen is float) else 0.0
	return out

## Phase 336 — a saved friend list as sorted unique player ids (letters, digits, `_` and `-`; never `self_id`), at
## most `MAX_FRIENDS`.
static func sanitize_friends(raw: Variant, self_id: String = "") -> Array:
	var seen := {}
	if raw is Array:
		for v in raw:
			if v is String and v != "" and v != self_id and v.length() <= 64 and _id_chars_ok(v):
				seen[v] = true
	var out: Array = seen.keys()
	out.sort()
	return out.slice(0, MAX_FRIENDS)

static func _id_chars_ok(s: String) -> bool:
	for i in s.length():
		var c := s.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 45):
			return false
	return true

## Phase 37 — the entries of a cooldown table whose deadline is still in the future, measured against wall-clock Unix
## seconds (the clock every other deadline in the project uses). Moved here from PlayerRegistry in Phase 336.
static func live_cooldowns(cooldowns: Variant, now: float = -1.0) -> Dictionary:
	var out := {}
	if not (cooldowns is Dictionary):
		return out
	var at: float = Time.get_unix_time_from_system() if now < 0.0 else now
	for iid in cooldowns:
		if float(cooldowns[iid]) > at:
			out[str(iid)] = float(cooldowns[iid])
	return out

## Phase 161 — a saved or synced XP table as { skill: non-negative int } with bounded names.
static func sanitize_skill_xp(raw: Variant) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for k in raw:
			if k is String and k != "" and k.length() <= 32 and (raw[k] is int or raw[k] is float) and is_finite(float(raw[k])):
				out[k] = clampi(int(raw[k]), 0, 100000000)
	return out

## Phase 300 — a saved dig remainder as { material: fraction of a yield unit in [0, 1) } with bounded names.
static func sanitize_remainders(raw: Variant) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for k in raw:
			if k is String and k != "" and k.length() <= 64 and (raw[k] is int or raw[k] is float) and is_finite(float(raw[k])):
				out[k] = clampf(float(raw[k]), 0.0, 0.999999)
	return out
