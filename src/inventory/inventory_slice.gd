extends Node
## Inventory slice — collects nearby loot pickups and tracks carried items.
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : pickup_requested(pickup_id)            — player aims at a pickup and clicks
##   OUT : item_picked_up(item_id, quantity)
##         inventory_full()
##         inventory_changed()                    — contents mutated (UI refresh)
## Pickups are collected on demand: PlayerSlice raycasts for the aimed pickup and
## emits pickup_requested; this slice resolves the item via loot_slice and adds it.
##
## Public API:
##   get_contents()                   -> Dictionary  { item_id: quantity }
##   get_item_count(item_id: String)  -> int
##   get_total_slots_used()           -> int
##   get_current_weight()             -> float
##   get_max_weight()                 -> float
##   get_max_slots()                  -> int
##   replace_contents(contents, durabilities = {})  — sync/load
##   is_owned_by(owner)               -> bool  (Phase 37: is a sync addressed to me?)
##   add_item(item_id, quantity, durabilities = [])  -> bool
##   consume_items(counts)            -> bool
##   consume_items_with_durability(counts) -> { success, removed }
##   can_add_items(counts)            -> bool
##   drop_item(item_id, quantity)     -> bool
##   drop_item_returning(item_id, quantity) -> { success, removed }
##   held_for_work(work)              -> String  (Phase 309: the held item, if it can do the work)
##   find_for_work(work)              -> String  (tests/inspection only: work reads the held item)
##   is_durable(item_id)              -> bool
##   get_durability(item_id)          -> float   (worst instance, -1 if none)
##   get_active_durability(item_id)   -> float   (most-worn usable instance, 0 if all broken, -1 if none)
##   get_max_durability(item_id)      -> float
##   get_durability_values(item_id)   -> Array   (per-instance copy)
##   get_durability_data()            -> Dictionary { item_id: Array }
##   get_condition(item_id)           -> String  (pristine → broken, "" if none)
##   condition_tiers_below_pristine(item_id) -> int
##   use_item(item_id, action_type)   -> bool
##   repair_item(item_id)             -> bool
##   transfer(src, dst, counts)       -> Dictionary { success, reason }  (static)
const Diag := preload("res://src/core/diag.gd")
const CarcassRules := preload("res://src/loot/carcass_rules.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")

## Inventory capacity comes from the Inventory entity in the fabric
## (GameData.PLAYERS["Inventory"].maxSlots / maxWeightKg), loaded in _ready().
## Initial values below match the fabric defaults.
var _max_slots: int = 30
var _max_weight: float = 50.0

## Weights for raw creature drops that are not fabric items (no .tres resource).
## Drop items, chances, and quantities live in each creature's `drops` fabric
## field (single source of truth); only the kg weight is runtime-local, so any
## weight change starts in this table.
const RAW_DROP_WEIGHTS: Dictionary = {
	"raw_boar_meat":         0.8,
	"boar_hide":             1.5,
	"boar_tusk":             0.4,
	"wolf_pelt":             1.2,
	"wolf_fang":             0.1,
	"alpha_wolf_fang":       0.2,
	"bison_meat":            1.2,
	"bison_hide":            3.0,
	"bison_bone":            1.0,
	"bison_horn":            0.5,
	"hawk_feather":          0.05,
	"hawk_talon":            0.1,
	"slug_shell_shard":      0.6,
	"superheated_slime_vial": 0.3,
	"lava_core_organ":       0.5,
	"gargoyle_wing_fragment": 0.8,
	"petrified_binding_stone": 0.9,
	"gargoyle_crest":        0.2,
	"glimmer_pelt":          0.9,
	"luminescent_reagent":   0.2,
	"glimmer_fur_tuft":      0.1,   # shed via the GlimmerFox tame (Phase 35)
	"veilstalker_venom_sac": 0.1,
	"shadow_phase_membrane": 0.5,
	"crystallised_phase_shard": 0.3,
	"void_scale":            0.6,
	"void_serpent_fang":     0.4,
	"phase_locked_core":     0.5,
	"rift_shard":            1.0,
	"void_core_crystal":     0.8,
	"warden_sigil":          0.2,
}

## Built at _ready() from GameData.MATERIALS (density) and GameData.ITEMS (weight).
var _item_weight_cache: Dictionary = {}
## Phase 234: the vehicle items (a raft, a boat). A packed vehicle takes a slot, but its weight rides on its own hull,
## so it never counts toward the pack's carried weight.
var _pack_free_items: Dictionary = {}

## Durability model: item_id -> Array of per-instance durability points.
## For a DURABLE item the array IS the durable stack — its `.size()` is the held
## quantity, and each entry is one instance's remaining points (a stack can mix a
## broken copy with a pristine one). Built from GameData.ITEMS for non-stackable
## items that declare a `durability` field (tools, weapons, armour, shields,
## unique tablets). Non-durable (stackable) items are NOT tracked here; their
## quantities live in `_contents`.
var _item_durability_cache: Dictionary = {}
var _durability: Dictionary = {}

## Issue #427 — quality grade of a stack ("poor" … "prime"), item_id -> grade. Only items whose stack carries a
## grade appear. A stack mixing grades holds the WORST (it never claims better than its worst unit), and
## a unit added without a grade to a stack that has units makes it ungraded. Entries of items no longer held
## are stale and never read: `get_quality` checks the count, and a fresh stack overwrites. Rides the
## durabilities dictionary of the sync / save payloads under QUALITY_KEY, so no signal or save field changes.
const QUALITY_KEY := "__quality"
var _quality: Dictionary = {}

## Durability points consumed per use, by action type. Actions without a
## specific entry fall back to DURABILITY_DECREMENT.
const DURABILITY_DECREMENT: float = 1.0
const ACTION_DECREMENT: Dictionary = {
	"mine": 1.0,
	"chop": 1.0,
	"dig": 1.0,
	"place": 1.0,
	"attack": 1.0,
}

## Condition tiers ordered pristine → broken, mirroring the fabric's
## DURABILITY_STATES (fabric/gameplay/items/shared.js). The index of a tier is
## exactly how many condition tiers below pristine it sits, so index == the
## number of tiers a repair must restore (0 = pristine, 3 = broken).
const DURABILITY_STATES: Array = ["pristine", "worn", "damaged", "broken"]

## Non-durable inventory: item_id -> quantity (stackable items only). Durable
## items are held in `_durability` (the array is the stack).
var _contents: Dictionary = {}
var _current_weight: float = 0.0
var _is_full: bool = false

## Reference to LootSlice, set by game_root at startup.
var loot_slice: Node = null

## Phase 37 — the player this inventory BELONGS to, so a bus-wide inventory sync can
## be filtered to its addressee. `""` means "this machine's own player" (the Phase 34
## `resolve_player` convention), which is what the game's own inventory and every
## isolated test rig use; PlayerRegistry stamps a peer's inventory with that peer's
## player id when it creates one, and the demo merchant's carries "merchant".
##
## This is a FILTER, never an authority: nothing here is used to authorize an action
## (the host binds an acting identity to the connection — see
## NetworkingSlice._actor_id).
var owner_id: String = ""

## The literals that denote THIS machine's own player on the bus: `""` (the
## `resolve_player` convention) and `"player"` (TradeSlice.PARTY_PLAYER and the
## defender id `combat_round_requested` has always used for the local body).
const LOCAL_OWNER_LITERALS: PackedStringArray = ["", "player"]

## False on a client, whose pack is the host's: it never removes goods on its own authority.
var is_authoritative: bool = true

func _ready() -> void:
	_load_capacity()
	_build_weight_cache()
	_build_durability_cache()
	GameBus.pickup_requested.connect(_on_pickup_requested)
	GameBus.item_drop_requested.connect(_on_item_drop_requested)
	GameBus.inventory_synced.connect(_on_inventory_synced)

## Phase 37 — is an inventory sync addressed to `owner` FOR this inventory?
##
## The signal is bus-wide, and one process holds several inventories (the local
## player's, one per connected peer created by the registry, the demo merchant's), so
## an unfiltered handler replaced EVERY inventory's contents with each sync it saw.
## The local bucket answers both of its literals — `""` and `"player"` name the same
## inventory (see LOCAL_OWNER_LITERALS) — and nothing else: a peer's sync is that
## peer's alone.
func is_owned_by(candidate: String) -> bool:
	if candidate == owner_id:
		return true
	return owner_id == "" and candidate in LOCAL_OWNER_LITERALS

## Client-side: replace local contents with a host-authoritative inventory.
## `durabilities` (item_id -> Array of per-instance points) carries condition in
## the sync/save payload. For a durable item the resolved array has exactly
## `contents[item_id]` entries: the payload's values are authoritative, a short
## payload is padded with its WORST carried value (never fabricated pristine),
## and a payload that omits the item preserves the LOCAL values for the overlap
## (keeping the WORST instances on a shrink, padding fresh/max for any excess) —
## with a warning, since omitting a durable item would otherwise silently reset
## it to pristine.
func replace_contents(contents: Dictionary, durabilities: Dictionary = {}) -> void:
	var new_contents := {}
	var new_durability := {}
	var new_weight := 0.0
	for item_id in contents:
		var qty: int = int(contents[item_id])
		if qty <= 0:
			continue
		if is_durable(item_id):
			new_durability[item_id] = _resolve_durability(item_id, qty, durabilities)
		else:
			new_contents[item_id] = qty
		new_weight += _item_weight(item_id) * float(qty)
	_contents = new_contents
	_durability = new_durability
	var graded = durabilities.get(QUALITY_KEY, {})
	_quality = {}
	if graded is Dictionary:
		for item_id in graded:
			if (new_contents.has(item_id) or new_durability.has(item_id)) and CarcassRules.grade_rank(str(graded[item_id])) >= 0:
				_quality[item_id] = str(graded[item_id])
	_current_weight = new_weight
	_is_full = false
	GameBus.inventory_changed.emit()

func _on_inventory_synced(synced_owner: String, contents: Dictionary, durabilities: Dictionary = {}) -> void:
	# Phase 37 — an inventory sync names its owner: applying it to every inventory in
	# the process clobbered the local player's pack, every peer's, and the demo
	# merchant's with whoever's contents happened to be synced.
	if not is_owned_by(synced_owner):
		return
	replace_contents(contents, durabilities)

func get_contents() -> Dictionary:
	var out := _contents.duplicate()
	for item_id in _durability:
		out[item_id] = (_durability[item_id] as Array).size()
	return out

func get_item_count(item_id: String) -> int:
	if is_durable(item_id):
		return (_durability.get(item_id, []) as Array).size()
	return _contents.get(item_id, 0)

func get_total_slots_used() -> int:
	return _contents.size() + _durability.size()

func get_current_weight() -> float:
	return _current_weight

func get_max_weight() -> float:
	return _max_weight

func get_max_slots() -> int:
	return _max_slots

## Drop quantity of item_id from inventory; returns true if successful.
func drop_item(item_id: String, quantity: int) -> bool:
	return bool(drop_item_returning(item_id, quantity).get("success", false))

## Drop `quantity` of `item_id`, returning the removed per-instance durability
## values (worst first) so a caller can carry the exact condition. Returns
## { success: bool, removed: Array }.
##
## `_on_item_drop_requested` uses it to hand the exact wear to the ground pickup.
func drop_item_returning(item_id: String, quantity: int) -> Dictionary:
	var have: int = get_item_count(item_id)
	if have < quantity or quantity <= 0:
		return { "success": false, "removed": [] }
	var w := _item_weight(item_id) * float(quantity)
	_current_weight = maxf(_current_weight - w, 0.0)
	var removed: Array = []
	if is_durable(item_id):
		removed = _remove_instances(item_id, quantity)
	elif have == quantity:
		_contents.erase(item_id)
	else:
		_contents[item_id] = have - quantity
	_is_full = false
	GameBus.inventory_changed.emit()
	return { "success": true, "removed": removed }

## Add quantity of item_id to the inventory, respecting slot + weight limits.
## Returns true on success; false if it would exceed either limit (no change).
## `durabilities` is an optional per-instance list (one entry per added unit) that
## sets each transferred instance's durability — used by the trade to carry a
## tool's condition across inventories; empty/omitted means fresh (max).
func add_item(item_id: String, quantity: int, durabilities: Array = [], quality: String = "") -> bool:
	if quantity <= 0:
		return true
	var add_weight := _item_weight(item_id) * float(quantity)
	if _current_weight + add_weight > _max_weight:
		return false
	var already_held: bool = get_item_count(item_id) > 0
	if not already_held and get_total_slots_used() >= _max_slots:
		return false
	_merge_quality(item_id, already_held, quality)
	if is_durable(item_id):
		_append_instances(item_id, quantity, durabilities)
	else:
		_contents[item_id] = _contents.get(item_id, 0) + quantity
	_current_weight += add_weight
	_is_full = false
	GameBus.inventory_changed.emit()
	GameBus.item_obtained.emit(owner_id, item_id)   # Phase 260 — a discovery input held counts
	return true

## Consume a { item_id: quantity } map atomically: returns true only if the
## entire map is available, in which case every item is removed together.
func consume_items(counts: Dictionary) -> bool:
	return bool(consume_items_with_durability(counts).get("success", false))

## Consume a { item_id: quantity } map atomically and return the per-instance
## durability values removed for each durable item (worst first), so a caller
## (the trade) can carry the exact condition to a recipient. Returns
## { success: bool, removed: { item_id: Array } }.
func consume_items_with_durability(counts: Dictionary) -> Dictionary:
	for item_id in counts:
		var qty: int = int(counts[item_id])
		if qty < 0 or get_item_count(item_id) < qty:   # Phase 382: a negative count would add items
			return { "success": false, "removed": {} }
	var removed := {}
	for item_id in counts:
		var qty: int = int(counts[item_id])
		var have: int = get_item_count(item_id)
		_current_weight = maxf(_current_weight - _item_weight(item_id) * float(qty), 0.0)
		if is_durable(item_id):
			var taken: Array = _remove_instances(item_id, qty)
			if not taken.is_empty():
				removed[item_id] = taken
		elif have == qty:
			_contents.erase(item_id)
		else:
			_contents[item_id] = have - qty
	_is_full = false
	GameBus.inventory_changed.emit()
	return { "success": true, "removed": removed }

## Whether a { item_id: quantity } map can be added without exceeding weight or
## slot limits. Non-mutating; used by CraftingSlice to pre-flight outputs.
func can_add_items(counts: Dictionary) -> bool:
	var weight := _current_weight
	var slots := get_total_slots_used()
	for item_id in counts:
		var qty: int = int(counts[item_id])
		weight += _item_weight(item_id) * float(qty)
		if get_item_count(item_id) <= 0:
			slots += 1
	if weight > _max_weight:
		return false
	if slots > _max_slots:
		return false
	return true

## Phase 296 — the held durable item that does `work` (an `Equipment.workTraits` work: "mine", "fell", "dig",
## "build", "pickLock", "dissect", "cutBone") fastest, by `EquipmentRules.work_speed`; broken items (durability 0)
## are skipped and ties keep the pack's order. Returns the item_id, or "" when nothing held can do it. With a stone
## pick and a ferrite pick held, the ferrite one wins as soon as it is in the pack. (tests/inspection only: work reads the held item)
func find_for_work(work: String) -> String:
	var best := ""
	var best_speed := 0.0
	for item_id in _item_durability_cache:
		if get_item_count(item_id) <= 0:
			continue
		var sp := EquipmentRules.work_speed(str(item_id), work)
		if sp <= best_speed or not _has_usable_instance(item_id):
			continue
		best = str(item_id)
		best_speed = sp
	return best

## Phase 309 — what this pack's owner holds in the hand (`owner_id` -> item id): the selected hotbar item, else the
## equipped main hand, "" for bare hands. Set by `HeldItemWiring` on each pack (an instance field, #799); unset (an isolated
## rig) means bare hands: a test rig gives its pack an explicit resolver (`test_support._rig_hand`).
var hand_resolver: Callable = Callable()

## Phase 309 — the item this pack's owner holds in the hand ("" = bare hands, or not in the pack). Only meaningful
## when `has_hand()` is true.
func held_item() -> String:
	if not hand_resolver.is_valid():
		return ""
	var item := str(hand_resolver.call(owner_id))
	return item if item != "" and get_item_count(item) > 0 else ""

## Phase 309 — whether a hand resolver is wired (false in an isolated rig: bare hands).
func has_hand() -> bool:
	return hand_resolver.is_valid()

## Phase 309 — the item this pack's owner HOLDS when it can do `work` (an `Equipment.workTraits` work), else "" (bare
## hands): work reads the hand, never the rest of the pack. A broken held item (durability 0) does not count.
func held_for_work(work: String) -> String:
	if not hand_resolver.is_valid():
		return ""
	var item := str(hand_resolver.call(owner_id))
	if item == "" or get_item_count(item) <= 0 or EquipmentRules.work_speed(item, work) <= 0.0:
		return ""
	if _item_durability_cache.has(item) and not _has_usable_instance(item):
		return ""
	return item

## Whether `item_id` has a durability field in the fabric (tools/weapons/armor).
func is_durable(item_id: String) -> bool:
	return _item_durability_cache.has(item_id)

## Current remaining durability for `item_id`, or -1.0 when the item has no
## durability model. Returns the WORST (most-worn) instance's durability, so a
## stack with any broken copy reports 0.
func get_durability(item_id: String) -> float:
	if not _item_durability_cache.has(item_id):
		return -1.0
	var arr: Array = _durability.get(item_id, [])
	if arr.is_empty():
		return -1.0
	var worst := float(arr[0])
	for v in arr:
		worst = minf(worst, float(v))
	return worst

## Maximum durability points for `item_id` from GameData.ITEMS, or -1.0.
func get_max_durability(item_id: String) -> float:
	return float(_item_durability_cache.get(item_id, -1.0))

## Durability of the instance work wears now: the most-worn USABLE one (what `use_item` picks), 0.0 when every copy
## is broken, -1.0 when the item has no durability model or is not held. The hotbar bar and details panel show it.
func get_active_durability(item_id: String) -> float:
	if not _item_durability_cache.has(item_id):
		return -1.0
	var arr: Array = _durability.get(item_id, [])
	if arr.is_empty():
		return -1.0
	var best := INF
	for v in arr:
		if float(v) > 0.0:
			best = minf(best, float(v))
	return 0.0 if best == INF else best

## Return a copy of the per-instance durability values for a held durable item
## (one entry per held unit), or an empty array when the item is not durable or
## not held. Used for inspection and internal-consistency tests.
func get_durability_values(item_id: String) -> Array:
	if not _item_durability_cache.has(item_id):
		return []
	return (_durability.get(item_id, []) as Array).duplicate()

## Serialize per-instance durability for the save/snapshot payloads:
## { item_id: Array } for every held durable item (deep-copied).
func get_durability_data() -> Dictionary:
	var out := {}
	for item_id in _durability:
		out[item_id] = (_durability[item_id] as Array).duplicate()
	var graded := get_quality_data()
	if not graded.is_empty():
		out[QUALITY_KEY] = graded
	return out

## Grade of the held stack of `item_id`, "" when none is held or the stack is ungraded.
func get_quality(item_id: String) -> String:
	if get_item_count(item_id) <= 0:
		return ""
	return str(_quality.get(item_id, ""))

## { item_id: grade } for every held graded stack.
func get_quality_data() -> Dictionary:
	var out := {}
	for item_id in _quality:
		if get_item_count(item_id) > 0:
			out[item_id] = _quality[item_id]
	return out

func _merge_quality(item_id: String, already_held: bool, grade: String) -> void:
	if not already_held:
		if grade != "" and CarcassRules.grade_rank(grade) >= 0:
			_quality[item_id] = grade
		else:
			_quality.erase(item_id)
		return
	var have: String = str(_quality.get(item_id, ""))
	if have == "":
		return
	if grade == "" or CarcassRules.grade_rank(grade) < CarcassRules.grade_rank(have):
		if grade == "":
			_quality.erase(item_id)
		else:
			_quality[item_id] = grade

## Current condition tier (pristine → worn → damaged → broken) for a durable
## item, derived from the WORST instance's durability vs. max. Non-durable items
## return "".
func get_condition(item_id: String) -> String:
	if not _item_durability_cache.has(item_id):
		return ""
	var max_d := get_max_durability(item_id)
	var cur := get_durability(item_id)
	if cur < 0.0:
		return ""
	return _condition_for(cur, max_d)

## Number of condition tiers below pristine for `item_id`, summed across every
## held instance — i.e. the total tiers a repair must restore to make the whole
## stack pristine (0 = already pristine). Non-durable items return 0.
func condition_tiers_below_pristine(item_id: String) -> int:
	if not _item_durability_cache.has(item_id):
		return 0
	var max_d := get_max_durability(item_id)
	var total := 0
	for v in _durability.get(item_id, []):
		total += DURABILITY_STATES.find(_condition_for(float(v), max_d))
	return total

## Use a held item for `action_type`. Returns true when the action is allowed
## (item held and, for durable items, not already broken); false when blocked
## (not held, or already broken). Using a durable item decrements its
## durability; when it crosses to 0 the item breaks (item_broke emitted), but
## the use that consumed the last point still counts as allowed — the tool
## breaks AS A RESULT of the use, it does not pre-empt it.
func use_item(item_id: String, action_type: String = "use") -> bool:
	if not _item_durability_cache.has(item_id):
		return get_item_count(item_id) > 0
	var arr: Array = _durability.get(item_id, [])
	if arr.is_empty():
		return false
	# Use the MOST-WORN usable instance (lowest durability still > 0), so wear
	# CONCENTRATES on one copy until it breaks — pristine copies stay pristine,
	# and a broken copy never blocks a still-usable one.
	var idx := -1
	var best := INF
	for i in arr.size():
		var v := float(arr[i])
		if v > 0.0 and v < best:
			best = v
			idx = i
	if idx == -1:
		GameBus.item_broke.emit(item_id)
		return false
	var dec := float(ACTION_DECREMENT.get(action_type, DURABILITY_DECREMENT))
	arr[idx] = maxf(float(arr[idx]) - dec, 0.0)
	_durability[item_id] = arr
	GameBus.inventory_changed.emit()
	if float(arr[idx]) <= 0.0:
		GameBus.item_broke.emit(item_id)
	return true

## Restore a held durable item's durability to its fabric maximum (pristine
## condition). Returns true when the item is held and durable; false otherwise
## (not held, or not a durable equipment item — stackable materials have no
## per-use durability model). No material/station/skill checks here — those
## live in CraftingSlice.repair(), which calls this once its own gates pass.
func repair_item(item_id: String) -> bool:
	if not _item_durability_cache.has(item_id):
		return false
	var arr: Array = _durability.get(item_id, [])
	if arr.is_empty():
		return false
	var max_d := float(_item_durability_cache[item_id])
	for i in arr.size():
		arr[i] = max_d
	_durability[item_id] = arr
	GameBus.inventory_changed.emit()
	return true

## Static: atomically move goods from `src` to `dst`. Consumes the FULL `give`
## (item_id -> quantity) from `src`, carrying each instance's exact per-instance
## durability, then adds only `receive` (item_id -> quantity) to `dst` with the
## removed values. `receive` defaults to `null` (deliver `give` — a lossless 1:1
## move); an explicit empty dict `{}` delivers nothing (burn the whole give).
## When `receive` is smaller than `give` the difference is destroyed — the trade
## uses this to burn the broker fee.
##
## Durability ordering: removed values are delivered WORST-first (ascending), so
## when `receive` < `give` the fee burns the BEST (highest-durability) instances
## and the receiver keeps the WORST — consistent with `_remove_instances` and
## `_worst_values`. The source stack's quality grade (#427) travels with the
## goods (#474), merged into `dst` by `add_item`'s worst-grade rule. Returns
## { success: bool, reason: String }.
static func transfer(src: Node, dst: Node, give: Dictionary, receive: Variant = null) -> Dictionary:
	var add: Dictionary = give
	if receive is Dictionary:
		add = receive
	if not bool(dst.can_add_items(add)):
		return { "success": false, "reason": "inventory_full" }
	for item_id in give:
		if int(src.get_item_count(item_id)) < int(give[item_id]):
			return { "success": false, "reason": "missing_goods" }
	# Read the grades before consuming: an emptied stack reports none.
	var grades := {}
	for item_id in add:
		grades[item_id] = str(src.get_quality(item_id))
	var consumed: Dictionary = src.consume_items_with_durability(give)
	if not bool(consumed.get("success", false)):
		return { "success": false, "reason": "missing_goods" }
	var removed: Dictionary = consumed.get("removed", {})
	for item_id in add:
		var qty: int = int(add[item_id])
		var dvals: Array = (removed.get(item_id, []) as Array).duplicate()
		dvals.sort()   # worst-first, so the fee burns the best instances
		if not bool(dst.add_item(item_id, qty, dvals, grades[item_id])):
			Diag.warn("InventorySlice.transfer: add_item failed for '%s' ×%d after consuming from source — goods lost" % [item_id, qty])
	return { "success": true, "reason": "" }

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

## The local player drops goods on the ground. Only a machine that owns the inventory may do it: a
## client's pack is the host's, so a client forwards a `drop_intent` instead (a local removal would be
## overwritten by the next sync and the goods would exist twice). The pickup carries the units' exact durability (see `_on_pickup_requested`).
func _on_item_drop_requested(item_id: String, quantity: int, position: Vector3) -> void:
	if not owner_id in LOCAL_OWNER_LITERALS:
		return   # the request is the local player's; a peer's bag held here (registry) is not it
	if not is_authoritative:
		if quantity > 0:
			GameBus.drop_intent.emit(item_id, quantity, position, "")   # the host drops it from its copy of this bag
		return
	if loot_slice == null or quantity <= 0:
		return
	var take := mini(quantity, get_item_count(item_id))
	if take <= 0:
		return
	var res := drop_item_returning(item_id, take)
	if not bool(res.get("success", false)):
		return
	loot_slice.spawn_pickup(item_id, take, position, res.get("removed", []))
	_is_full = false

func _on_pickup_requested(pickup_id: String) -> void:
	if not owner_id in LOCAL_OWNER_LITERALS:
		return   # only the local player's bag answers its own click (a peer's bag held here would steal it)
	if not is_authoritative:
		GameBus.pickup_intent.emit(pickup_id, "")   # the host owns the pickup and this bag
		return
	if loot_slice == null:
		return
	var p: Dictionary = loot_slice.get_pickup(pickup_id)
	if p.is_empty():
		return
	_try_pickup(pickup_id, p["item_id"], p["quantity"], p.get("durabilities", []))

func _try_pickup(pickup_id: String, item_id: String, quantity: int, durabilities: Array = []) -> void:
	if _is_full:
		Diag.warn("InventorySlice: cannot pick up '%s' — inventory full" % item_id)
		return

	var add_weight := _item_weight(item_id) * float(quantity)
	if _current_weight + add_weight > _max_weight:
		Diag.warn("InventorySlice: '%s' ×%d would exceed weight limit (%.1f/%.1f kg)" % [
			item_id, quantity, _current_weight + add_weight, _max_weight])
		GameBus.inventory_full.emit()
		_is_full = true
		return

	# Check slot budget for new item types.
	var already_have := get_item_count(item_id) > 0
	var would_add_slot := not already_have
	if would_add_slot and get_total_slots_used() >= _max_slots:
		Diag.warn("InventorySlice: cannot pick up '%s' — no free slots (%d/%d)" % [
			item_id, get_total_slots_used(), _max_slots])
		GameBus.inventory_full.emit()
		_is_full = true
		return

	# Consume the world pickup if LootSlice is available.
	if loot_slice != null:
		var p: Dictionary = loot_slice.consume_pickup(pickup_id)
		if p.is_empty():
			return   # already claimed by someone else

	# Add to inventory. add_item re-checks capacity and handles durability init +
	# weight bookkeeping + inventory_changed.
	if not add_item(item_id, quantity, durabilities):
		Diag.warn("InventorySlice: add_item failed for '%s' during pickup" % item_id)
		return

	GameBus.item_picked_up.emit(item_id, quantity)
	preload("res://src/chat/gathered.gd").tell("", "pickup", { item_id: quantity })   # Phase 372

	# Re-check full state after pickup.
	if get_total_slots_used() >= _max_slots or _current_weight >= _max_weight:
		if not _is_full:
			_is_full = true
			GameBus.inventory_full.emit()

## Load inventory capacity from the Inventory entity (GameData.PLAYERS).
func _load_capacity() -> void:
	var res: Resource = GameData.PLAYERS.get("Inventory", null)
	if res != null:
		_max_slots = int(res.get("maxSlots"))
		_max_weight = float(res.get("maxWeightKg"))

func _build_weight_cache() -> void:
	# Seed with raw-drop weights (creature drops not in the item or material fabric).
	_item_weight_cache.merge(RAW_DROP_WEIGHTS)
	# Verify every drop item referenced in creature fabric has a weight entry.
	# Keys come from the single source of truth (creature drop tables); RAW_DROP_WEIGHTS
	# must cover all of them — warn here so new fabric drops are never silently weightless.
	for creature_id in GameData.CREATURES:
		var res: Resource = GameData.CREATURES[creature_id]
		if res == null:
			continue
		var raw_drops = res.get("drops")
		var drops_arr: Array = []
		if raw_drops is Array:
			drops_arr = raw_drops
		elif raw_drops is String and raw_drops != "":
			var parsed = JSON.parse_string(raw_drops)
			if parsed is Array:
				drops_arr = parsed
		for entry in drops_arr:
			if entry is not Dictionary:
				continue
			var item_id: String = str(entry.get("item", ""))
			if item_id == "":
				continue
			# Skip items that have a fabric resource — those get their weight from ITEMS below.
			if GameData.ITEMS.has(item_id):
				continue
			if not _item_weight_cache.has(item_id):
				Diag.warn("InventorySlice: drop item '%s' (from creature '%s') has no weight in RAW_DROP_WEIGHTS — defaulting to 0 kg. Add it to RAW_DROP_WEIGHTS." % [item_id, creature_id])
	# Fabric raw materials (mined from terrain) declare density (g/cm³); use that
	# as a per-unit kg weight so mined items aren't weightless.
	for key in GameData.MATERIALS:
		var res: Resource = GameData.MATERIALS[key]
		if res != null:
			_item_weight_cache[key] = float(res.get("density"))
	# Override/extend with fabric item weights from GameData.ITEMS (authoritative).
	for key in GameData.ITEMS:
		var res: Resource = GameData.ITEMS[key]
		if res != null:
			_item_weight_cache[key] = float(res.get("weight"))
	_pack_free_items.clear()
	for kind: String in VehicleRules.kinds():
		var vehicle_item := str(VehicleRules.spec(kind).get("item", ""))
		if vehicle_item != "":
			_pack_free_items[vehicle_item] = true

## Build the durability cache from GameData.ITEMS: only non-stackable items
## that declare a `durability` field (tools, weapons, armour, shields, unique
## tablets) are tracked as per-instance durable equipment. Stackable items
## (materials, components, food, potions, magical shards) also carry a
## `durability` field, but it models freshness / potency / charge / structural
## integrity — mechanics a per-use decrement must NOT apply to. `stackable` is
## the fabric's own discriminator: equipment is always non-stackable.
func _build_durability_cache() -> void:
	for key in GameData.ITEMS:
		var res: Resource = GameData.ITEMS[key]
		if res == null:
			continue
		if bool(res.get("stackable")):
			continue
		var d = res.get("durability")
		if d != null and float(d) > 0.0:
			_item_durability_cache[key] = float(d)

## Weight of one unit of `item_id` in kg (Phase 310: the details panel). A boat reads its own 120 kg here; the pack
## does not carry it (see `_item_weight`).
func item_weight(item_id: String) -> float:
	return float(_item_weight_cache.get(item_id, 0.0))

## True when `item_id` names an item a pack can hold (the fabric's items and materials, creature drops).
func is_known_item(item_id: String) -> bool:
	return _item_weight_cache.has(item_id)

## The weight one unit of `item_id` adds to the pack (kg). Every weight sum (add, craft pre-flight, pick-up, the trade)
## goes through here, so they agree. A vehicle item weighs nothing in the pack (Phase 234): its weight is its hull's.
func _item_weight(item_id: String) -> float:
	if _pack_free_items.has(item_id):
		return 0.0
	return float(_item_weight_cache.get(item_id, 0.0))

## Resolve the per-instance durability array for a durable `item_id` held at
## `qty`. The payload's values (`durabilities[item_id]`) are authoritative: a
## short payload is padded with its WORST carried value (never fabricated
## pristine), and a payload that omits the item falls back to the LOCAL values —
## keeping the WORST instances on a shrink and granting fresh (max) for any
## excess. A durable item absent from both payload and local is fresh, with a
## warning (the omission would otherwise silently reset it to pristine).
func _resolve_durability(item_id: String, qty: int, durabilities: Dictionary) -> Array:
	var max_d := float(_item_durability_cache[item_id])
	var payload: Array = durabilities.get(item_id, [])
	if not payload.is_empty():
		# Clamp every payload value to [0, max]: an above-max value never
		# fabricates condition beyond pristine, and a negative value becomes
		# broken (0).
		return _worst_values(_clamp_values(payload, max_d), qty)
	# Only warn about an omission when the payload is NON-EMPTY but still lacks
	# this item — that is a partial sync silently resetting the item. A fully
	# empty payload is the documented old-save signal and is handled quietly.
	var warn := not durabilities.is_empty()
	var local: Array = _durability.get(item_id, [])
	if local.is_empty():
		if warn:
			Diag.warn("InventorySlice: sync/save payload omits durability for durable item '%s' — granting pristine copies" % item_id)
		return _fresh_values(max_d, qty)
	if warn:
		Diag.warn("InventorySlice: sync/save payload omits durability for durable item '%s' — preserving local wear (worst-first)" % item_id)
	if local.size() < qty:
		# Preserve the local wear, pad the excess fresh (max) — those are new
		# instances the player never held.
		var padded := local.duplicate()
		for i in qty - local.size():
			padded.append(max_d)
		return _worst_values(padded, qty)
	return _worst_values(local, qty)

## Return the `qty` lowest durability values from `vals`, sorted ascending.
## When `vals` is longer than `qty` the best (highest) values are dropped, so a
## shrinking sync keeps the WORST instances; when `vals` is shorter, the excess
## is padded with the worst carried value (a short payload must not fabricate
## pristine copies).
func _worst_values(vals: Array, qty: int) -> Array:
	var out: Array = []
	if vals.is_empty() or qty <= 0:
		return out
	var sorted := vals.duplicate()
	sorted.sort()   # ascending durability: worst (lowest) first
	var worst := float(sorted[0])
	for i in qty:
		if i < sorted.size():
			out.append(sorted[i])
		else:
			out.append(worst)
	return out

## A fresh (pristine) durability array of `qty` entries, each the fabric max.
func _fresh_values(max_d: float, qty: int) -> Array:
	var arr: Array = []
	for i in qty:
		arr.append(max_d)
	return arr

## Clamp every durability value to [0, max], so a payload carrying an
## above-max or negative value resolves to a legal per-instance point.
func _clamp_values(vals: Array, max_d: float) -> Array:
	var out: Array = []
	for v in vals:
		out.append(clampf(float(v), 0.0, max_d))
	return out

## Append `qty` per-instance durability entries to `item_id`. Each entry takes
## its value from `durabilities[i]` (clamped) when present; any remainder beyond
## the payload is fresh (max). No-op for non-durable items.
func _append_instances(item_id: String, qty: int, durabilities: Array) -> void:
	if not _item_durability_cache.has(item_id):
		return
	var arr: Array = _durability.get(item_id, [])
	var max_d := float(_item_durability_cache[item_id])
	for i in qty:
		var d := max_d
		if i < durabilities.size():
			d = clampf(float(durabilities[i]), 0.0, max_d)
		arr.append(d)
	_durability[item_id] = arr

## Remove `qty` per-instance durability entries from `item_id`, taking the WORST
## (most-worn, lowest-durability) instances first, and return the removed values
## sorted worst-first in BOTH branches — so a caller that takes fewer than the
## full stack always receives the worst subset (the fee burns the best). A
## partial removal keeps the better-condition instances. Erases the key when the
## stack empties. Returns an empty array for non-durable/unheld items.
func _remove_instances(item_id: String, qty: int) -> Array:
	if not _durability.has(item_id):
		return []
	var arr: Array = _durability[item_id]
	var sorted := arr.duplicate()
	sorted.sort()   # ascending durability: worst (lowest) first
	if qty >= arr.size():
		_durability.erase(item_id)
		return sorted
	_durability[item_id] = sorted.slice(qty)
	return sorted.slice(0, qty)

## Whether any held instance of `item_id` still has durability > 0.
func _has_usable_instance(item_id: String) -> bool:
	for v in _durability.get(item_id, []):
		if float(v) > 0.0:
			return true
	return false

## Map a durability value to its condition tier string (pristine → broken).
func _condition_for(cur: float, max_d: float) -> String:
	if cur <= 0.0:
		return DURABILITY_STATES[3]
	if cur >= max_d:
		return DURABILITY_STATES[0]
	if cur >= max_d * 0.5:
		return DURABILITY_STATES[1]
	return DURABILITY_STATES[2]
