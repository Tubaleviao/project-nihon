extends RefCounted
## Phase 347 — which world snapshots to keep (pure). A snapshot is named by its UTC time, `YYYYMMDD-HHMMSS`.
##
## A policy keeps the newest snapshot of each of the last `hourly` hours, `daily` days and `weekly` weeks (UTC
## calendar) that hold one; the two newest snapshots are always kept, whatever the policy says: the newest may hold damage
## the one before it does not (a `/backup` after a griefing, in the same hour as the last automatic one).
##
## #1017 — "newest" means taken last. A clock that is wrong, or was, stamps snapshots out of order, and nothing on disk
## says which clock was right, so each snapshot also carries the number of its capture (`seqs`, {stamp: number}; 0 or
## missing for one from before the numbers, older than any numbered one). In a slot the last one taken wins, so a
## snapshot stamped ahead of time cannot take the place of a real one once the calendar reaches it.

const DEFAULT_HOURLY := 6
const DEFAULT_DAILY := 7
const DEFAULT_WEEKLY := 4
const DEFAULT_MAX_BYTES := 2147483648   # the disk cap for all snapshots together

const HOUR := 3600
const DAY := 86400
const WEEK := 604800
const WEEK_START := 345600   # 1970-01-05, the first Monday
const ALWAYS_KEPT := 2
const CLOCK_SLACK := DAY   # a stamp less than this ahead of the clock is a clock running a little behind, not a wrong one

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
## Stamps later than `now` (the clock was once wrong) follow the policy on their own: they never crowd out real ones.
static func keep(stamps: Array, policy: Dictionary, now: int, seqs: Dictionary = {}) -> Array:
	var past: Array = []
	var future: Array = []
	for s in stamps:
		var t := unix_for(str(s))
		if t >= 0:
			(future if t > now else past).append(str(s))
	var kept := {}
	for group: Array in [past, future]:
		group.sort()
		group.reverse()   # newest first; the stamp sorts like time
		for s in in_order(group, now, seqs).slice(-ALWAYS_KEPT):
			kept[s] = true
		_pick(group, HOUR, 0, int(policy.get("hourly", 0)), kept, seqs)
		_pick(group, DAY, 0, int(policy.get("daily", 0)), kept, seqs)
		_pick(group, WEEK, WEEK_START, int(policy.get("weekly", 0)), kept, seqs)
	return (future + past).filter(func(s: String) -> bool: return kept.has(s))

## `stamps` in the order they were taken, oldest first: by number, then (none has one, or a copied folder repeats one)
## the ones stamped later than `now` before the rest, since the newest was taken just now, then by stamp.
static func in_order(stamps: Array, now: int, seqs: Dictionary) -> Array:
	var out := stamps.duplicate()
	out.sort_custom(func(a: Variant, b: Variant) -> bool: return _taken_before(str(a), str(b), now, seqs))
	return out

static func _taken_before(a: String, b: String, now: int, seqs: Dictionary) -> bool:
	var na := int(seqs.get(a, 0))
	var nb := int(seqs.get(b, 0))
	if na != nb:
		return na < nb
	var late_a := now >= 0 and unix_for(a) > now
	if late_a != (now >= 0 and unix_for(b) > now):
		return late_a
	return a < b

## Keep the newest snapshot of each of the `count` newest slots that hold one. A slot is a fixed piece of the UTC
## calendar (an hour, a day, a week from Monday), not an age: the last snapshot of a day stays that day's as time passes
## (Phase 384). Only slots that hold a snapshot are counted, so an outage of any length ages nothing out.
static func _pick(newest_first: Array, span: int, offset: int, count: int, kept: Dictionary, seqs: Dictionary) -> void:
	var best := {}   # slot -> the last snapshot taken in it
	for s in newest_first:
		var slot := _slot(s, span, offset)
		if not best.has(slot):
			if best.size() >= count:
				break
			best[slot] = s
		elif int(seqs.get(s, 0)) > int(seqs.get(best[slot], 0)):
			best[slot] = s
	for s in best.values():
		kept[s] = true

## The stamps to delete so the total of `sizes` ({stamp: bytes}) fits `max_bytes`. The last snapshot taken (`in_order`;
## `now` < 0 = no stamp is later) is never listed. Within that rule (Phase 384):
## - the one taken before it goes only when nothing else is left: the one just taken may hold damaged or griefed state.
##   A snapshot stamped ahead of time therefore goes before it, however small the cap (#1017);
## - before it, the generations go last: first the older snapshots of a day that has a newer one, then of a week, then
##   the oldest;
## - stamps later than `now` are thinned apart from the real ones, from whichever side holds more, so neither a clock
##   that was ahead nor one that is behind now lets one side push the other out: with room for three, history from
##   before a clock fell behind is still there.
static func over_cap(sizes: Dictionary, max_bytes: int, now: int = -1, seqs: Dictionary = {}) -> Array:
	var past: Array = []
	var future: Array = []
	var total := 0
	for s in sizes:
		total += int(sizes[s])
		(future if now >= 0 and unix_for(str(s)) > now else past).append(s)
	past.sort()   # oldest first
	future.sort()
	var last: Array = in_order(sizes.keys(), now, seqs).slice(-ALWAYS_KEPT)
	var spare := func(s: Variant) -> bool: return not last.has(s)
	var drop: Array = []
	while total > max_bytes and past.size() + future.size() > 1:
		var group := future if past.is_empty() or (not future.is_empty() and future.size() >= past.size()) else past
		if not group.any(spare):
			group = past if group == future else future
		var victim: String = last[0]
		if group.any(spare):
			victim = _victim(group)
			if last.has(victim):
				victim = group.filter(spare)[0]
		past.erase(victim)
		future.erase(victim)
		drop.append(victim)
		total -= int(sizes[victim])
	return drop

## The stamp of `oldest_first` the cap drops next. Never the last one while there is another, nor the one before it
## while there is a third.
static func _victim(oldest_first: Array) -> String:
	for slot: Array in [[DAY, 0], [WEEK, WEEK_START]]:
		for i in oldest_first.size() - 2:
			if _slot(oldest_first[i], slot[0], slot[1]) == _slot(oldest_first[i + 1], slot[0], slot[1]):
				return oldest_first[i]
	return oldest_first[0]

static func _slot(stamp: String, span: int, offset: int) -> int:
	return floori(float(unix_for(stamp) - offset) / float(span))

static func _days_in(year: int, month: int) -> int:
	if month == 2:
		return 29 if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0 else 28
	return 30 if month in [4, 6, 9, 11] else 31
