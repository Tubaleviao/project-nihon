extends RefCounted
## Moderation rules (Phase 344) — the pure half of `/kick`, `/ban` and `/mute`: what a duration means, whether an entry
## still holds at a time, and what a ban binds. The numbers and locale keys are the fabric's `Moderation` table. No
## state lives here: `ModerationStore` keeps the lists, `ModerationCommands` runs the commands on the host.
##
## An entry is `{ name, handle, until, at, by, reason }`, kept under the identity it binds. `until` is a unix time, or
## `FOREVER`.

const CharacterRoster := preload("res://src/character/character_roster.gd")
const I18n := preload("res://src/core/i18n.gd")

const FOREVER := 0
## Seconds left of an entry that never runs out.
const NO_END := -1
## The identity of an account no player key is bound to (a player from before Phase 228): this and the account id.
const LEGACY_PREFIX := "id:"
const MAX_NAME_CHARS := 64
const MAX_IDENTITY_CHARS := 128
## Digits a duration may have: enough for any that passes the maximum check, and no overflow.
const MAX_DIGITS := 9

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("Moderation", null)

static func commands() -> Array:
	var r := _res()
	return (r.get("commands") as Dictionary).keys() if r != null else []

static func bound(id: String) -> int:
	var r := _res()
	return int((r.get("bounds") as Dictionary).get(id, 1)) if r != null else 1

## The locale key of a refusal or notice.
static func key(id: String) -> String:
	var r := _res()
	return str((r.get("messages") as Dictionary).get(id, "")) if r != null else ""

## `30m`, `12h`, `7d` or `perm`: `{ ok, seconds, error }`, `seconds` being `NO_END` for `perm` and `error` the message id.
static func parse_duration(text: String) -> Dictionary:
	var r := _res()
	var typed := text.strip_edges().to_lower()
	if r == null or typed == "":
		return { "ok": false, "seconds": 0, "error": "badDuration" }
	if typed == str(r.get("permanent")):
		return { "ok": true, "seconds": NO_END, "error": "" }
	var units: Dictionary = r.get("units")
	var unit := typed.right(1)
	var digits := typed.left(-1)
	if not units.has(unit) or digits == "" or digits.length() > MAX_DIGITS:
		return { "ok": false, "seconds": 0, "error": "badDuration" }
	for i in digits.length():
		if digits.unicode_at(i) < 48 or digits.unicode_at(i) > 57:
			return { "ok": false, "seconds": 0, "error": "badDuration" }
	var seconds := digits.to_int() * int(units[unit])
	if seconds <= 0:
		return { "ok": false, "seconds": 0, "error": "badDuration" }
	if seconds > bound("maxSeconds"):
		return { "ok": false, "seconds": 0, "error": "longDuration" }
	return { "ok": true, "seconds": seconds, "error": "" }

## When an entry made at `now` for `seconds` ends.
static func until_of(seconds: int, now: int) -> int:
	return FOREVER if seconds == NO_END else now + seconds

## Whether `entry` still holds at `now`: up to, and not including, the second it ends.
static func active(entry: Dictionary, now: int) -> bool:
	if entry.is_empty():
		return false
	var until := int(entry.get("until", 0))
	return until == FOREVER or now < until

## Seconds left at `now` (`NO_END` for a permanent entry, 0 for one that ended).
static func left(entry: Dictionary, now: int) -> int:
	var until := int(entry.get("until", 0))
	return NO_END if until == FOREVER else maxi(0, until - now)

## What a ban or mute binds: the key fingerprint of the account, else (an account with no key) the account id.
static func identity(fingerprint: String, account: String) -> String:
	if fingerprint != "":
		return fingerprint
	return LEGACY_PREFIX + account if account != "" else ""

## The identities a joining connection answers to: its proved key, the account that key is bound to and the old id it
## presents (an account banned before a key was bound to it).
static func identities(fingerprint: String, account: String, legacy_id: String = "") -> Array:
	var out: Array = []
	for id in [identity(fingerprint, ""), identity("", account), identity("", legacy_id)]:
		if id != "" and not out.has(id):
			out.append(id)
	return out

## The entry of `entries` that holds at `now` for any of `ids`, or {}.
static func find_active(entries: Dictionary, ids: Array, now: int) -> Dictionary:
	for id in ids:
		var e: Dictionary = entries.get(id, {})
		if active(e, now):
			return e
	return {}

static func valid_identity(id: Variant) -> bool:
	if not (id is String) or (id as String).length() > MAX_IDENTITY_CHARS:
		return false
	if (id as String).begins_with(LEGACY_PREFIX):
		return (id as String).length() > LEGACY_PREFIX.length()
	return CharacterRoster.valid_fingerprint(id)

## A list read from disk: malformed and ended entries dropped, at most `cap` kept (those ending last first).
static func clean_entries(raw: Variant, now: int, cap: int) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	var ids: Array = (raw as Dictionary).keys().filter(func(id: Variant) -> bool: return _sound(id, raw[id]) and active(raw[id], now))
	if ids.size() > cap:
		var ends := func(id: Variant) -> float: return INF if int(raw[id]["until"]) == FOREVER else float(raw[id]["until"])
		ids.sort_custom(func(a: Variant, b: Variant) -> bool: return ends.call(a) > ends.call(b))
		ids = ids.slice(0, cap)
	for id in ids:
		var e: Dictionary = raw[id]
		out[id] = {
			"name": str(e.get("name", "")).left(MAX_NAME_CHARS), "handle": str(e.get("handle", "")).left(MAX_NAME_CHARS),
			"until": int(e["until"]), "at": int(e["at"]) if _is_number(e.get("at", null)) else 0,
			"by": str(e.get("by", "")).left(MAX_IDENTITY_CHARS), "reason": str(e.get("reason", "")).left(bound("maxReasonLength")),
		}
	return out

static func _sound(id: Variant, e: Variant) -> bool:
	return valid_identity(id) and e is Dictionary and _is_number(e.get("until", null)) and int(e["until"]) >= 0

## How many entries of a list read from disk `clean_entries` loses though they have not ended: malformed ones and those
## past `cap`. A list of another shape counts as one; a missing list as none.
static func lost_entries(raw: Variant, now: int, cap: int) -> int:
	if raw == null:
		return 0
	if not (raw is Dictionary):
		return 1
	var ended := (raw as Dictionary).keys().filter(func(id: Variant) -> bool: return _sound(id, raw[id]) and not active(raw[id], now)).size()
	return (raw as Dictionary).size() - ended - clean_entries(raw, now, cap).size()

static func _is_number(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))

## Seconds left as a message argument each client words in its own locale (`I18n.resolve_arg`).
static func time_arg(seconds: int) -> String:
	return I18n.REF_PREFIX + "left:" + str(seconds)
