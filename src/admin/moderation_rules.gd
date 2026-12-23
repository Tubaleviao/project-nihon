extends RefCounted
## Phase 344 — moderation as pure reads of the fabric's `Moderation` table: a typed duration, whether a ban or mute
## still holds, which entry names a joining player, and the words for the time left. No state and no node.

const PERMANENT := 0.0   # an entry's `until`: it never runs out

static func table() -> Dictionary:
	var r: Resource = GameData.WORLD_SYSTEMS.get("Moderation", null)
	var v: Variant = r.get("rules") if r != null else null
	return v if v is Dictionary else {}

static func bound(name: String) -> int:
	return int(table().get(name, 0))

static func is_command(name: String) -> bool:
	return (table().get("commands", {}) as Dictionary).has(name)

## `30m`, `12h`, `7d` or the permanent word: `{ ok, seconds, error }`, `seconds` 0 for permanent, `error` a catalog key.
static func parse_duration(typed: String) -> Dictionary:
	var t := table()
	var word := typed.to_lower()
	if word == str(t.get("permWord", "")):
		return { "ok": true, "seconds": 0.0, "error": "" }
	var unit := word.right(1)
	var digits := word.left(-1)
	var units: Dictionary = t.get("units", {})
	if not units.has(unit) or digits == "" or digits.length() > 9:
		return { "ok": false, "seconds": 0.0, "error": "moderation.err.duration" }
	for c in digits:
		if c < "0" or c > "9":
			return { "ok": false, "seconds": 0.0, "error": "moderation.err.duration" }
	var seconds := float(digits.to_int()) * float(units[unit])
	if seconds <= 0.0:
		return { "ok": false, "seconds": 0.0, "error": "moderation.err.duration" }
	if seconds > float(bound("maxDurationDays")) * 86400.0:
		return { "ok": false, "seconds": 0.0, "error": "moderation.err.too_long" }
	return { "ok": true, "seconds": seconds, "error": "" }

## The end time of an entry made at `now` for `seconds` (0 = permanent).
static func until(now: float, seconds: float) -> float:
	return PERMANENT if seconds <= 0.0 else now + seconds

static func is_active(entry: Dictionary, now: float) -> bool:
	var end := float(entry.get("until", -1.0))
	return end == PERMANENT or now < end

## Seconds an entry still has; 0 for a permanent one.
static func left(entry: Dictionary, now: float) -> float:
	var end := float(entry.get("until", PERMANENT))
	return 0.0 if end == PERMANENT else maxf(end - now, 1.0)

## What an entry binds: the account's key fingerprint, and the account id for an account no key is bound to yet (one
## from before Phase 228), which would otherwise walk back in with its first key.
static func binding(fingerprint: String, account: String) -> Dictionary:
	return { "key": fingerprint, "account": account if fingerprint == "" else "" }

## Whether `entry` names the player with this key, or one of these accounts.
static func names(entry: Dictionary, fingerprint: String, accounts: Array) -> bool:
	var key := str(entry.get("key", ""))
	if key != "" and key == fingerprint:
		return true
	var account := str(entry.get("account", ""))
	return account != "" and accounts.has(account)

## `{ key, args }` of a timed message: `base` plus the unit the time left reads best in, the count last in the args.
static func timed(base: String, seconds: float, args: Array = []) -> Dictionary:
	if seconds <= 0.0:
		return { "key": base + ".perm", "args": args }
	if seconds > 2.0 * 86400.0:
		return { "key": base + ".days", "args": args + [ceili(seconds / 86400.0)] }
	if seconds > 2.0 * 3600.0:
		return { "key": base + ".hours", "args": args + [ceili(seconds / 3600.0)] }
	return { "key": base + ".minutes", "args": args + [ceili(seconds / 60.0)] }
