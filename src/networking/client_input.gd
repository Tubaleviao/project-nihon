extends RefCounted
## Phase 397 — what a client may put in a packet's fields, and what of it may reach the host's log.
##
## `fault` is asked once per client packet, before any handler reads it: `int()`, `float()` and `bool()` raise a
## SCRIPT ERROR on a list, a table or null, and a typed signal does on any other type, so a field of the wrong type
## refuses the whole packet here. `warn` is the only way a client's text or a client-caused refusal is logged: at most
## LINES_PER_WINDOW lines of a kind per window whoever sends them, so neither one flooding peer nor many can fill the
## disk; what was left out is counted on the next line. Kinds are literals in the code, so their number is fixed.
## Main thread only.

const Diag := preload("res://src/core/diag.gd")

const LINES_PER_WINDOW := 5
const WINDOW_MS := 10000.0
const MAX_LOG_CHARS := 32
const MAX_NUMBER := 1.0e15   ## past this a float no longer holds every whole number, and `int()` may wrap

## Top-level packet fields by the type every handler that reads them needs. A field not named here is read as text
## (`str`, which takes anything) or checked by its handler.
const NUMBERS := ["seq", "quantity", "price", "qty", "peer_id", "index", "protocol"]
const FLAGS := ["accept"]
const TABLES := ["give", "want"]

## kind -> { at_ms, lines, dropped }
static var _windows: Dictionary = {}

static func is_number(v: Variant) -> bool:
	return v is int or (v is float and is_finite(v) and absf(v) <= MAX_NUMBER)

## The first field of `payload` whose value no handler can convert, or "".
static func fault(payload: Dictionary) -> String:
	for key in NUMBERS:
		if payload.has(key) and not is_number(payload[key]):
			return key
	for key in FLAGS:
		if payload.has(key) and not payload[key] is bool:
			return key
	for key in TABLES:
		if payload.has(key) and not payload[key] is Dictionary:
			return key
	return ""

## A client's value as it may stand in a log line: short, on one line, no control characters.
static func clip(v: Variant) -> String:
	var text := str(v).left(MAX_LOG_CHARS)
	var out := ""
	for c in text:
		out += c if c.unicode_at(0) >= 32 and not (c.unicode_at(0) >= 127 and c.unicode_at(0) < 160) \
				and not c.unicode_at(0) in [0x2028, 0x2029] else "?"
	return out

## Log `line` under `kind`; false when the kind has had its lines for this window.
static func warn(kind: String, line: String, now_ms: float = -1.0) -> bool:
	var now := now_ms if now_ms >= 0.0 else float(Time.get_ticks_msec())
	var w: Dictionary = _windows.get(kind, {})
	if w.is_empty() or now - float(w["at_ms"]) >= WINDOW_MS or now < float(w["at_ms"]):
		var missed := int(w.get("dropped", 0))
		w = { "at_ms": now, "lines": 0, "dropped": 0 }
		_windows[kind] = w
		if missed > 0:
			line += " (%d more like it were not logged)" % missed
	if int(w["lines"]) >= LINES_PER_WINDOW:
		w["dropped"] = int(w["dropped"]) + 1
		return false
	w["lines"] = int(w["lines"]) + 1
	Diag.warn(line)
	return true

## Tests: every kind starts a new window.
static func reset_log() -> void:
	_windows.clear()
