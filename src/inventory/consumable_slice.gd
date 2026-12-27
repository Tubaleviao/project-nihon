extends RefCounted
## Phase 341 — the host's record of eating and drinking: who used what, when each effect kind works again and which
## effects still run. `ConsumableRules` says what one use does; the wiring supplies the callables that read and change a
## body. Nothing here is saved: an effect ends on death, when its player leaves and when the server stops.

const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")

const REASON_RATE := "hud.use.refused.rate"
const REASON_NOT_HELD := "hud.use.refused.not_held"
const REASON_DOWN := "hud.use.refused.down"
const REASON_FULL := "hud.use.refused.full"
## Seconds between two use intents of one player; an intent inside it is dropped without an answer.
const RATE_SECONDS := 0.25
## Running effects reach the body this often, so a heal over time is one packet a second, not one a frame.
const STEP_SECONDS := 1.0

## `(pid) -> Node` the pack, `(pid) -> bool` whether the body is up, `(pid, amount)` for a heal and for a hurt.
var inventory_for: Callable
var is_up: Callable
## `(pid) -> bool` whether a heal would do nothing; the food is then kept.
var is_full: Callable = func(_pid: String) -> bool: return false
var heal: Callable
var hurt: Callable
## `() -> float` seconds on a clock that never goes back (a test sets its own).
var clock: Callable = func() -> float: return float(Time.get_ticks_msec()) / 1000.0

var _last: Dictionary = {}       # pid -> time of the last intent
var _ready_at: Dictionary = {}   # pid -> { effect kind -> the time it works again }
var _running: Dictionary = {}    # pid -> { effect kind -> { effect, since, applied } }

## One use of `item_id` by `pid`. Returns `{ reason, use, effect }`; a refusal (`reason` not "") changes nothing.
func use(pid: String, item_id: String) -> Dictionary:
	var now: float = clock.call()
	if _last.has(pid) and now - float(_last[pid]) < RATE_SECONDS:
		return _refused(REASON_RATE)
	_last[pid] = now
	if not bool(is_up.call(pid)):
		return _refused(REASON_DOWN)
	var inv: Node = inventory_for.call(pid)
	if not ConsumableRules.is_edible(item_id):
		return _refused(ConsumableRules.REASON_NOT_EDIBLE)
	if inv == null or int(inv.get_item_count(item_id)) <= 0:
		return _refused(REASON_NOT_HELD)
	# The worst unit is the one a use takes, so its condition decides.
	var broken := str(inv.get_condition(item_id)) == "broken"
	var got := ConsumableRules.use(item_id, broken, _ready_at.get(pid, {}), now)
	if str(got["reason"]) != "":
		return _refused(str(got["reason"]))
	if str(got["effect"].get("kind", "")) in ["heal", "heal_over_time"] and bool(is_full.call(pid)):
		return _refused(REASON_FULL)
	if not bool(inv.consume_items({ item_id: 1 })):
		return _refused(REASON_NOT_HELD)
	var cooldown_kind := str(got["cooldown_kind"])
	if not _ready_at.has(pid):
		_ready_at[pid] = {}
	_ready_at[pid][cooldown_kind] = now + ConsumableRules.cooldown_of(cooldown_kind)
	var effect: Dictionary = got["effect"]
	if ConsumableRules.remaining(effect, 0.0) > 0.0:
		if not _running.has(pid):
			_running[pid] = {}
		_running[pid][str(effect["kind"])] = { "effect": effect, "since": now, "applied": 0.0 }
	else:
		heal.call(pid, ConsumableRules.health_between(effect, 0.0, 0.0))
	return { "reason": "", "use": got["use"], "effect": effect }

## Apply what the running effects owe, end those that are over or whose body is down, and forget spent clocks.
func tick() -> void:
	var now: float = clock.call()
	for pid: String in _running.keys():
		if not bool(is_up.call(pid)):
			_running.erase(pid)
			continue
		var rows: Dictionary = _running[pid]
		for kind: String in rows.keys():
			var row: Dictionary = rows[kind]
			var at := now - float(row["since"])
			var over := ConsumableRules.remaining(row["effect"], at) <= 0.0
			if not over and at - float(row["applied"]) < STEP_SECONDS:
				continue
			var amount := ConsumableRules.health_between(row["effect"], float(row["applied"]), at)
			row["applied"] = at
			if over:
				rows.erase(kind)
			if amount > 0.0:
				heal.call(pid, amount)
			elif amount < 0.0:
				hurt.call(pid, -amount)
		if rows.is_empty():
			_running.erase(pid)
	for pid: String in _ready_at.keys():
		var clocks: Dictionary = _ready_at[pid]
		for kind: String in clocks.keys():
			if now >= float(clocks[kind]):
				clocks.erase(kind)
		if clocks.is_empty():
			_ready_at.erase(pid)
	for pid: String in _last.keys():
		if now - float(_last[pid]) >= RATE_SECONDS:
			_last.erase(pid)

## The factor on `pid`'s rest regeneration now (1 without a running `regen` effect).
func regen_factor(pid: String) -> float:
	var row: Variant = (_running.get(pid, {}) as Dictionary).get("regen", null)
	return ConsumableRules.regen_factor(row["effect"], float(clock.call()) - float(row["since"])) if row is Dictionary else 1.0

func is_running(pid: String) -> bool:
	return _running.has(pid)

static func _refused(reason: String) -> Dictionary:
	return { "reason": reason, "use": "", "effect": {} }
