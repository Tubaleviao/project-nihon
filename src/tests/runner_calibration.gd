extends RefCounted
## Phase 393 — how fast is the machine this playtest ran on? A fixed workload, timed on the main thread after the last
## step. It calls no game code, so a slower game never reads as a slower machine: `tools/check_playtest_budget.py`
## places each step's budget between the normal and the slow runner's by this number (docs/perf/playtest-budget.json,
## `calibration`).
##
## Changing the work changes the number: bump VERSION, measure both kinds of runner again and update the budget file,
## which names the version its numbers were taken with.

const VERSION := 1
const SAMPLES := 9
const ROUNDS := 6000

## {version, ms (the median sample), samples}
static func measure() -> Dictionary:
	var samples: Array = []
	for i in SAMPLES:
		var t0 := Time.get_ticks_usec()
		work()
		samples.append((Time.get_ticks_usec() - t0) / 1000.0)
	var sorted := samples.duplicate()
	sorted.sort()
	return { "version": VERSION, "ms": sorted[SAMPLES / 2], "samples": samples }

## What a frame's GDScript does most: float math, dictionary and array traffic, sorting, small strings. Returns a
## checksum, the same on every machine.
static func work() -> int:
	var table := {}
	var x := 0.5
	var sum := 0
	for i in ROUNDS:
		x = fposmod(sin(x * 12.9898 + i) * 43758.5453, 1.0)
		var cell := Vector2i(i % 97, i % 89)
		table[cell] = float(table.get(cell, 0.0)) + x
		sum = (sum * 31 + i) & 0xFFFFFF
	var values: Array = []
	for cell: Vector2i in table:
		values.append(cell.x * 1000 + cell.y)
	values.sort_custom(func(a: int, b: int) -> bool: return a < b)
	for i in range(0, values.size(), 7):
		sum = (sum + ("%d|%d" % [values[i], i]).length()) & 0xFFFFFF
	return sum
