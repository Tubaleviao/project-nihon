extends "res://src/core/wiring.gd"
## Phase 341 — eating and drinking on the bus. A client sends the item's id and nothing else; the host binds the user to
## the connection, asks `ConsumableSlice`, heals or hurts the body it simulates and tells that player alone. The HUD line
## of a running effect is presentation: the host's clock decides, the player's machine counts the seconds down.

const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")
const ConsumableSlice := preload("res://src/inventory/consumable_slice.gd")
const PlayerRegistry := preload("res://src/persistence/player_registry.gd")
const I18n := preload("res://src/core/i18n.gd")

const EFFECT_KINDS := ["heal_over_time", "regen", "poison"]
const MAX_SECONDS := 3600.0
const POISON_CAUSE := "status:poison"

var slice := ConsumableSlice.new()
## This machine's own running effects: kind -> the time (s, this machine's clock) it ends.
var _own: Dictionary = {}

func _connect_all() -> void:
	slice.inventory_for = func(pid: String) -> Node: return root._registry.get_inventory(pid)
	slice.is_up = is_up
	slice.is_full = is_full
	slice.heal = func(pid: String, amount: float) -> void: root._gesture_wiring._regen(pid, amount)
	slice.hurt = _hurt
	if root._player != null:
		root._player.extra_status = hud_line
	connect_bus(GameBus.hotbar_use_requested, _on_hotbar_use)
	connect_bus(GameBus.use_item_intent, on_use_intent)
	connect_bus(GameBus.consumable_used, _on_used)

# ---------------------------------------------------------------------------
# Host
# ---------------------------------------------------------------------------

## Whether `pid`'s body can eat: this machine's own while alive, a peer while connected and not down.
func is_up(pid: String) -> bool:
	if pid == str(root._registry.local_player_id):
		return root._player != null and bool(root._player.is_alive())
	return root._registry.get_peer_id(pid) != 0 and not PlayerRegistry.is_downed(root._registry.get_hp(pid))

## Whether a heal would do nothing for `pid`, by the same health the heal lands on (`GestureWiring._regen`).
func is_full(pid: String) -> bool:
	if pid == str(root._registry.local_player_id):
		return root._player != null and float(root._player.get_hp()) >= float(root._player.max_hp)
	var hp: float = root._registry.get_hp(pid)
	return hp < 0.0 or hp >= float(root._registry.max_hp_of(pid))

func _hurt(pid: String, amount: float) -> void:
	GameBus.player_damaged.emit(amount, POISON_CAUSE, "player" if pid == str(root._registry.local_player_id) else pid)

## Host: `player_id` ("" for this machine's own player) uses one `item_id`. On a client the same signal is the outbound
## one: the item id goes to the host.
func on_use_intent(item_id: String, player_id: String) -> void:
	if player_id == "" and root._ui != null and root._ui.hotbar != null:
		root._ui.hotbar.note_eating(item_id)   # before the unit leaves the pack: an eaten-up food keeps its box
	if root._is_client:
		if player_id == "" and root._networking != null:
			root._networking._broadcast({ "type": "use_item_intent", "id": item_id })
		return
	var own := str(root._registry.local_player_id)
	var pid := own if player_id == "" or player_id == "player" else player_id
	if pid == "":
		return
	var got: Dictionary = slice.use(pid, item_id)
	var reason := str(got["reason"])
	if reason != "":
		if reason != ConsumableSlice.REASON_RATE:   # an answer to a flood would only double it
			GameBus.system_message.emit(reason, [], pid)
		return
	var kind := str(got["effect"].get("kind", ""))
	var seconds := ConsumableRules.remaining(got["effect"], 0.0)
	GameBus.system_message.emit("hud.use.poisoned" if kind == "poison" else "hud.use." + str(got["use"]), [I18n.ref("item", item_id)], pid)
	if pid == own:
		GameBus.inventory_changed.emit()
		GameBus.consumable_used.emit(str(got["use"]), kind, seconds)
		return
	root._chest_wiring._push_inventory(pid)
	root._networking._deliver(root._registry.get_peer_id(pid), { "type": "item_used", "use": got["use"], "kind": kind, "seconds": seconds })

func tick(_delta: float) -> void:
	if not root._is_client:
		slice.tick()

# ---------------------------------------------------------------------------
# This machine's player
# ---------------------------------------------------------------------------

## The interact key with nothing else to act on: use what the selected hotbar box holds, when it is food or drink.
func _on_hotbar_use() -> void:
	var bar: Variant = root._ui.hotbar if root._ui != null else null
	var item := str(bar.selected_item()) if bar != null else ""
	if ConsumableRules.is_edible(item):
		GameBus.use_item_intent.emit(item, "")

## Client: the host's `item_used` packet, checked field by field.
static func read_used(payload: Dictionary) -> Dictionary:
	var use: Variant = payload.get("use", "")
	var kind: Variant = payload.get("kind", "")
	var seconds: Variant = payload.get("seconds", 0.0)
	if not (use is String and ["eat", "drink"].has(use)) or not kind is String:
		return {}
	if not ((seconds is float or seconds is int) and is_finite(float(seconds))):
		return {}
	return { "use": use, "kind": kind if EFFECT_KINDS.has(kind) else "", "seconds": clampf(float(seconds), 0.0, MAX_SECONDS) }

func _on_used(_use: String, kind: String, seconds: float) -> void:
	if EFFECT_KINDS.has(kind) and seconds > 0.0:
		_own[kind] = _now() + seconds

static func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0

## The HUD's part for the running effects, "Mending 12s"; "" when none runs or the body is down.
func hud_line() -> String:
	if root._player == null or not bool(root._player.is_alive()):
		_own.clear()
	var parts: PackedStringArray = []
	for kind: String in _own.keys():
		var left := float(_own[kind]) - _now()
		if left <= 0.0:
			_own.erase(kind)
		else:
			parts.append(line_of(kind, left))
	return ", ".join(parts)

static func line_of(kind: String, left: float) -> String:
	return I18n.t("hud.status", [I18n.t("hud.effect." + kind), I18n.number(ceilf(left), 0)])
