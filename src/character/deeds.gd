extends RefCounted
## Phase 342 — the host's record of the work that can be repeated for ever (`WorkSkills` rows with a cap: discover, voyage,
## trade, lead): the pure half. One Dictionary per character, saved with its record:
##   cells   { "x,z": 1 }              the discovery cells it was paid for, at most `MAX_CELLS`
##   voyage  { hour, km, metres }      kilometres paid in in-game hour `hour`, and the metres steered toward the next
##   trade   { partner: [day, count] } what each partner's trades paid on in-game day `day`
##   lead    { day, count, recruits: { account: day } }
## Every function answers what the row pays now and notes it. The rows come from the fabric, the facts from the host.

const MAX_CELLS := 4096
const MAX_PARTNERS := 256
const MAX_RECRUITS := 256
const MAX_KEY := 96

## Whether entering discovery cell `cell` pays: its first time, while the character has cells left to be paid for.
static func discover(d: Dictionary, cell: String, limits: Dictionary) -> bool:
	var cells: Dictionary = d.get_or_add("cells", {})
	if cells.has(cell) or cells.size() >= mini(int(limits.get("cap", 0)), MAX_CELLS):
		return false
	cells[cell] = 1
	return true

## The kilometres `metres` more at the helm complete and pay in in-game hour `hour`. A kilometre past the cap is spent
## unpaid, so it is not saved up for the next hour.
static func voyage(d: Dictionary, metres: float, hour: int, limits: Dictionary) -> int:
	var v: Dictionary = d.get_or_add("voyage", { "hour": hour, "km": 0, "metres": 0.0 })
	if int(v["hour"]) != hour:
		v["hour"] = hour
		v["km"] = 0
	v["metres"] = float(v["metres"]) + maxf(metres, 0.0)
	var whole := floori(float(v["metres"]) / 1000.0)
	if whole < 1:
		return 0
	v["metres"] = float(v["metres"]) - whole * 1000.0
	var paid := clampi(int(limits.get("cap", 0)) - int(v["km"]), 0, whole)
	v["km"] = int(v["km"]) + paid
	return paid

## Whether a trade with `partner` on in-game day `day` pays.
static func trade(d: Dictionary, partner: String, day: int, limits: Dictionary) -> bool:
	var t: Dictionary = d.get_or_add("trade", {})
	for p: String in t.keys():
		if int(t[p][0]) != day:
			t.erase(p)
	var n := int(t[partner][1]) if t.has(partner) else 0
	if n >= int(limits.get("cap", 0)) or (n == 0 and t.size() >= MAX_PARTNERS):
		return false
	t[partner] = [day, n + 1]
	return true

## Whether leading pays on in-game day `day`: a ratified proposal (`recruit` ""), or `recruit` joining the clan, which
## pays again only `repeatDays` after it last did.
static func lead(d: Dictionary, recruit: String, day: int, limits: Dictionary) -> bool:
	var l: Dictionary = d.get_or_add("lead", { "day": day, "count": 0, "recruits": {} })
	if int(l["day"]) != day:
		l["day"] = day
		l["count"] = 0
	var recruits: Dictionary = l["recruits"]
	for r: String in recruits.keys():
		if day - int(recruits[r]) >= int(limits.get("repeatDays", 1)):
			recruits.erase(r)
	if int(l["count"]) >= int(limits.get("cap", 0)):
		return false
	if recruit != "":
		if recruits.has(recruit) or recruits.size() >= MAX_RECRUITS:
			return false
		recruits[recruit] = day
	l["count"] = int(l["count"]) + 1
	return true

## A saved record as one this file wrote: unknown keys, bad types and entries past the bounds are dropped.
static func sanitize(raw: Variant) -> Dictionary:
	var out := {}
	if not raw is Dictionary:
		return out
	var cells := {}
	for k: Variant in _dict(raw, "cells"):
		if cells.size() < MAX_CELLS and _key_ok(k):
			cells[k] = 1
	if not cells.is_empty():
		out["cells"] = cells
	var v := _dict(raw, "voyage")
	if not v.is_empty():
		out["voyage"] = { "hour": _int(v.get("hour")), "km": maxi(_int(v.get("km")), 0),
			"metres": clampf(_num(v.get("metres")), 0.0, 1000.0) }
	var partners := {}
	var t := _dict(raw, "trade")
	for k: Variant in t:
		if partners.size() < MAX_PARTNERS and _key_ok(k) and t[k] is Array and (t[k] as Array).size() == 2:
			partners[k] = [_int(t[k][0]), maxi(_int(t[k][1]), 0)]
	if not partners.is_empty():
		out["trade"] = partners
	var l := _dict(raw, "lead")
	if not l.is_empty():
		var recruits := {}
		var r := _dict(l, "recruits")
		for k: Variant in r:
			if recruits.size() < MAX_RECRUITS and _key_ok(k):
				recruits[k] = _int(r[k])
		out["lead"] = { "day": _int(l.get("day")), "count": maxi(_int(l.get("count")), 0), "recruits": recruits }
	return out

static func _dict(from: Dictionary, key: String) -> Dictionary:
	var v: Variant = from.get(key)
	return v if v is Dictionary else {}

static func _key_ok(k: Variant) -> bool:
	return k is String and k != "" and (k as String).length() <= MAX_KEY

static func _num(v: Variant) -> float:
	return float(v) if (v is int or v is float) and is_finite(float(v)) else 0.0

static func _int(v: Variant) -> int:
	return int(clampf(_num(v), -1.0e9, 1.0e9))
