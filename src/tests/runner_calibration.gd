extends RefCounted
## Phase 393 — how fast this machine is, from a fixed workload that runs no game code. The playtest bot times it
## in its own process and writes it to the report (`calibration_ms`); `tools/check_playtest_budget.py` scales the
## frame budgets by it, so the timing gate judges the code and not the runner GitHub handed out.
##
## The workload must never change without measuring `calibration.reference_ms` again (docs/perf/playtest-budget.json):
## bump `VERSION`, which the budget file repeats and the gate compares; tools/check_budget_history.js then asks for
## a new entry for both numbers.

const VERSION := 1
const ROUNDS := 12         ## the fastest round counts: a stall or a busy neighbour only ever adds time
const ENTITIES := 600
const PASSES := 6
const CHECKSUM := 598439   ## what one round returns: a different sum is a different workload

## Milliseconds of the fastest round.
static func measure(rounds: int = ROUNDS) -> float:
	var best := INF
	for i in maxi(1, rounds):
		var t := Time.get_ticks_usec()
		workload()
		best = minf(best, float(Time.get_ticks_usec() - t) / 1000.0)
	return best

static var _best_ms := INF   ## the fastest `sample()` of this process

## Measure again and return the fastest time so far.
static func sample() -> float:
	_best_ms = minf(_best_ms, measure())
	print("[Playtest] calibration %.2f ms on %s" % [_best_ms, OS.get_processor_name()])
	return _best_ms

## What the playtest report carries for tools/check_playtest_budget.py. `calibration_cpu` decides nothing: it says which
## CPU a reading in an old report is from (`reference_ms` is one CPU's, read here).
static func report_fields() -> Dictionary:
	return { "calibration_ms": _best_ms, "calibration_version": VERSION, "calibration_cpu": OS.get_processor_name() }

## The per-step budgets of `budgets` for a machine whose round took `ms`: only the steps named in `calibration.steps`
## follow the machine (fight reads no slower on a slow runner); the rest and the tables are untouched.
static func scaled(budgets: Dictionary, ms: float) -> Dictionary:
	var table: Dictionary = budgets.get("calibration", {})
	var by := scale(ms, table)
	var out := budgets.duplicate()
	for key in table.get("steps", []):
		if budgets.get(key) is float or budgets.get(key) is int:
			out[key] = float(budgets[key]) * by
	return out

## What a budget is multiplied by on a machine whose round took `ms`: `table` is the budget file's `calibration`.
static func scale(ms: float, table: Dictionary) -> float:
	var reference := float(table.get("reference_ms", 0.0))
	if reference <= 0.0 or not is_finite(ms):
		return 1.0
	return clampf(ms / reference, float(table.get("min_scale", 1.0)), float(table.get("max_scale", 1.0)))

## The shape of a frame's script work: dictionaries of entities, vector steps, distance checks, a sort, string keys.
static func workload() -> int:
	var entities := {}
	for i in ENTITIES:
		entities["e%d" % i] = { "pos": Vector3(i % 37, 0.0, i % 41), "speed": 1.0 + float(i % 5), "seen": 0 }
	var centre := Vector3(18.0, 0.0, 20.0)
	for p in PASSES:
		for id in entities:
			var e: Dictionary = entities[id]
			var to: Vector3 = centre - (e["pos"] as Vector3)
			if to.length_squared() > 100.0:
				e["pos"] = (e["pos"] as Vector3) + to.normalized() * float(e["speed"]) * 0.05
			else:
				e["seen"] = int(e["seen"]) + 1
	var order: Array = entities.keys()
	order.sort_custom(func(a: String, b: String) -> bool:
		var sa := int(entities[a]["seen"])
		var sb := int(entities[b]["seen"])
		return sa > sb or (sa == sb and a < b))
	var total := 0
	for i in order.size():
		total = (total * 31 + int(entities[order[i]]["seen"]) * (i + 1)) % 1000003
	return total
