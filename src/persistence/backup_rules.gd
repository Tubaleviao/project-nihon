extends RefCounted
## Phase 347 — which world snapshots to keep (pure). A snapshot is named by its UTC time, `YYYYMMDD-HHMMSS`.
##
## A policy keeps the newest snapshot of each of the last `hourly` hours, `daily` days and `weekly` weeks
## that hold one; the single newest snapshot is always kept, whatever the policy says.

const DEFAULT_HOURLY := 6
const DEFAULT_DAILY := 7
const DEFAULT_WEEKLY := 4
const DEFAULT_MAX_BYTES := 2147483648   # the disk cap for all snapshots together

const HOUR := 3600
const DAY := 86400
const WEEK := 604800

## `{ "hourly": n, "daily": n, "weekly": n, "max_bytes": n }` from `--backup-policy=6,7,4[,bytes]` text.
## A bad or negative field falls back to its default.
static func parse_policy(text: String) -> Dictionary:
	var out := { "hourly": DEFAULT_HOURLY, "daily": DEFAULT_DAILY, "weekly": DEFAULT_WEEKLY, "max_bytes": DEFAULT_MAX_BYTES }
	var keys := ["hourly", "daily", "weekly", "max_bytes"]
	var parts := text.split(",", false)
	for i in mini(parts.size(), keys.size()):
		var p := parts[i].strip_edges()
		if p.is_valid_int() and int(p) >= 0:
			out[keys[i]] = int(p)
	return out

## The folder name for a unix time, e.g. `20261220-221500`.
static func stamp_for(unix: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d%02d%02d-%02d%02d%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"], d["second"]]

## The unix time of a stamp, or -1 when `stamp` is not one.
static func unix_for(stamp: String) -> int:
	if stamp.length() != 15 or stamp[8] != "-":
		return -1
	var digits := stamp.substr(0, 8) + stamp.substr(9)
	for c in digits:
		if c < "0" or c > "9":
			return -1
	var d := { "year": int(stamp.substr(0, 4)), "month": int(stamp.substr(4, 2)), "day": int(stamp.substr(6, 2)),
		"hour": int(stamp.substr(9, 2)), "minute": int(stamp.substr(11, 2)), "second": int(stamp.substr(13, 2)) }
	if d["month"] < 1 or d["month"] > 12 or d["day"] < 1 or d["day"] > _days_in(d["year"], d["month"]) or d["hour"] > 23 or d["minute"] > 59 or d["second"] > 59:
		return -1
	return Time.get_unix_time_from_datetime_dict(d)

## The stamps of `stamps` to keep under `policy` as of time `now`, newest first. Unparseable stamps are never listed
## (and so never pruned by a caller that only deletes what is not kept and is a valid stamp).
static func keep(stamps: Array, policy: Dictionary, now: int) -> Array:
	var valid: Array = []
	for s in stamps:
		if unix_for(str(s)) >= 0:
			valid.append(str(s))
	valid.sort()
	valid.reverse()   # newest first; the stamp sorts like time
	var kept := {}
	if not valid.is_empty():
		kept[valid[0]] = true
	_pick(valid, now, HOUR, int(policy.get("hourly", 0)), kept)
	_pick(valid, now, DAY, int(policy.get("daily", 0)), kept)
	_pick(valid, now, WEEK, int(policy.get("weekly", 0)), kept)
	var out: Array = []
	for s in valid:
		if kept.has(s):
			out.append(s)
	return out

static func _pick(valid: Array, now: int, span: int, count: int, kept: Dictionary) -> void:
	var seen := {}
	for s in valid:   # newest first: the first one in a bucket is the bucket's newest
		var age := now - unix_for(s)
		var bucket := int(floor(float(maxi(age, 0)) / float(span)))
		if bucket >= count or seen.has(bucket):
			continue
		seen[bucket] = true
		kept[s] = true

## The stamps to delete so the total of `sizes` ({stamp: bytes}) fits `max_bytes`, oldest first, never the newest.
static func over_cap(sizes: Dictionary, max_bytes: int) -> Array:
	var stamps: Array = sizes.keys()
	stamps.sort()   # oldest first
	var total := 0
	for s in stamps:
		total += int(sizes[s])
	var drop: Array = []
	var i := 0
	while total > max_bytes and i < stamps.size() - 1:
		drop.append(stamps[i])
		total -= int(sizes[stamps[i]])
		i += 1
	return drop

static func _days_in(year: int, month: int) -> int:
	if month == 2:
		return 29 if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0 else 28
	return 30 if month in [4, 6, 9, 11] else 31
