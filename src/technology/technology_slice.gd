extends Node
## Technology slice — holds PER-PLAYER research status and gates recipes behind
## the technology tree (Phase 13; per-player since Phase 34). Recipes stay locked
## until their owning technology is researched, making "KnowledgeIsProgression"
## real, not text.
##
## The fabric is the single source of truth: each technology's structured `tech`
## json field (fabric/gameplay/technology/index.js) carries recipe unlocks,
## prerequisite technologies, research duration (seconds), and the material cost
## consumed on beginResearch. Status lives here per player, seeded "locked" and
## transitioning locked -> researching -> unlocked.
##
## Why per-player (Phase 34): one process-wide status dictionary made a single
## client's research unlock the technology for EVERY player on the host, and the
## material cost came off the host's own inventory — a peer could spend the host's
## materials and hand the whole server a free technology tree. Status is now keyed
## on the server-issued player_id (the same key the record and the inventory use),
## and materials are consumed from `inventory_for(player_id)`.
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : research_requested(tech_id)
##         research_intent(tech_id, player_id)    — Phase 34: who is researching
##   OUT : research_resolved(result)    { tech_id, success, reason, status, player_id }
##         technology_unlocked(tech_id, player_id)
##         research_points_synced(player_id, points)  — Phase 124: the balance changed
##         research_intent(tech_id, "")           — client forwards to the host
##
## Public API (every call takes an optional `player_id`; "" means THIS machine's
## local player — see `resolve_player`):
##   begin_research(tech_id, player_id := "")     -> Dictionary  (validate + consume)
##   complete_research(tech_id, player_id := "")  -> Dictionary  (force-complete)
##   is_unlocked(tech_id, player_id := "")        -> bool
##   is_recipe_unlocked(recipe_id, player_id := "") -> bool
##   get_recipe_tech(recipe_id)                   -> String
##   get_status(tech_id, player_id := "")         -> String
##   get_statuses(player_id := "")                -> Dictionary
##   apply_statuses(statuses, player_id := "")    -> void   (persistence restore)
##   inventory_for(player_id)                     -> Node
##   get_points(player_id := "")                  -> int    (Phase 124 research-point balance)
##   points_for(source)                           -> int    (the fabric rule: craft, gather, firstCraftOfRecipe)
##   grant_points(player_id, source, amount)      -> int    (host-only; the points actually granted)
##   note_craft(recipe_id, player_id := "")       -> int    (host-only; craft + first-craft points)
##
## Phase 124 — research points. `begin_research` spends the technology's fabric
## `researchCost` from the researcher's balance, which is host-owned and earned from
## play by the `ResearchPointRule` table. The balance (and the recipes whose first-craft
## bonus was paid) rides the per-player status snapshot under reserved keys that no
## technology can collide with, so every save and sync path carries it; a snapshot
## without them (a legacy save) loads as 0 points and no recipes crafted.

const ProjectRules := preload("res://src/settlement/project_rules.gd")
const I18n := preload("res://src/core/i18n.gd")

const STATE_LOCKED := "locked"
const STATE_RESEARCHING := "researching"
const STATE_UNLOCKED := "unlocked"

## Reserved snapshot keys (Phase 124); technology keys are `Tech*`, so these never collide.
const POINTS_KEY := "_research_points"
const CRAFTED_KEY := "_first_crafts"

## Fallback rule table when GameData has no ResearchPointRule (a slice built before
## GameData loads); mirrors the fabric default.
const DEFAULT_RULES := { "craft": 1, "gather": 1, "firstCraftOfRecipe": 3, "maxPoints": 5000, "windowSeconds": 600, "windowCap": 60 }
## Phase 260 — the reserved snapshot key for the discovery inputs a player has held.
const SEEN_KEY := "_seen"
## Phase 209 — the reserved snapshot key for the station recipes and settlement projects a player learnt from a
## blueprint (a technology learnt from a book is simply "unlocked").
const LEARNT_KEY := "_learnt"
## Phase 362 — the reserved key for the research under way in a player's RECORD: { tech: unix end time } on the host's
## clock, so a reconnect or a reload resumes the same clock however old the record is.
const ENDS_KEY := "_research_ends"
## Phase 362 — its form on the WIRE (`wire_statuses`): { tech: seconds left }. A client's clock need not agree with the
## host's, so it is never sent an absolute time.
const LEFT_KEY := "_research_left"
## The rule keys that are point sources (the rest of the table are caps).
const SOURCES := ["craft", "gather", "firstCraftOfRecipe"]

## Set by game_root so research can consume material costs from inventory. The
## fallback inventory when no per-player registry is wired (isolated unit tests)
## or when no player id resolves.
var inventory_slice: Node = null

## Set by game_root: the PlayerRegistry, which owns one inventory per player.
## When wired, `inventory_for(player_id)` resolves the researcher's own inventory.
var player_registry: Node = null

## Authority mode: true on the host / single-player (this slice resolves the
## research), false on a client (it forwards the intent to the host, which is the
## only machine that owns the player records and their inventories).
var is_authoritative: bool = true

## player_id -> { tech key -> state string }. Created lazily per player.
var _status: Dictionary = {}
## Phase 260 — pid -> { item: true }: the discovery inputs each player has held.
var _seen: Dictionary = {}
var _discovery_items: Dictionary = {}
var _discovery_items_built := false

## player_id -> { tech key -> wall-clock deadline (Unix seconds) } for
## auto-completion in _process.
var _research_end_at: Dictionary = {}

## player_id -> research-point balance (host-owned; a client only mirrors it).
var _points: Dictionary = {}

## Test seam and clock: seconds, for the per-window earn cap.
var now_sec: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

## player_id -> { "start": seconds, "earned": int } for the earn window now open.
var _window: Dictionary = {}

## player_id -> { recipe key -> true } for recipes whose first-craft bonus was paid.
var _first_crafts: Dictionary = {}

## Reverse index: recipe key -> owning technology key. Built once in _ready().
var _recipe_tech: Dictionary = {}

## Phase 209 — player_id -> { recipe or project key -> true } learnt from a blueprint.
var _learnt: Dictionary = {}

## Phase 209 — item key -> every recipe that outputs it, for "knows how to make a project's materials".
var _item_recipe: Dictionary = {}

func _ready() -> void:
	_build_recipe_index()
	GameBus.item_obtained.connect(_on_item_obtained)
	GameBus.research_requested.connect(_on_research_requested)
	GameBus.research_intent.connect(_on_research_intent)

func _process(_delta: float) -> void:
	_tick_research()

# ---------------------------------------------------------------------------
# Player resolution
# ---------------------------------------------------------------------------

## The player a call is about: the id it was given, or THIS machine's local player
## when the caller passed "" (the default every existing call site uses). On a
## client — and in an isolated unit test with no registry — the local id is "" and
## that single bucket IS the machine's own player.
func resolve_player(player_id: String) -> String:
	if player_id != "":
		return player_id
	return local_player_id()

## The local player's id on this machine, or "" when no registry is wired.
func local_player_id() -> String:
	if player_registry != null and "local_player_id" in player_registry:
		return str(player_registry.local_player_id)
	return ""

## The inventory a research by `player_id` resolves against: that player's own
## inventory from the registry when one is wired, else the slice's fallback.
func inventory_for(player_id: String) -> Node:
	if player_id != "" and player_registry != null and player_registry.has_method("get_inventory"):
		return player_registry.get_inventory(player_id)
	return inventory_slice

## The status dictionary for `player_id`, seeded "locked" for every technology the
## fabric knows. Lazy: a player who has never researched costs nothing until
## something asks for their status.
func _status_for(player_id: String) -> Dictionary:
	if not _status.has(player_id):
		var seeded: Dictionary = {}
		for tech_key in GameData.TECHNOLOGIES:
			seeded[tech_key] = STATE_LOCKED
		_status[player_id] = seeded
	return _status[player_id]

## Phase 260 — a discovery technology (fabric `tech.discovery`) is never researched: a player who has held
## every input of the recipes it unlocks (each at some time, not necessarily together) knows it.
static func is_discovery(tech_id: String) -> bool:
	var res: Resource = GameData.TECHNOLOGIES.get(tech_id, null)
	var tech: Variant = res.get("tech") if res != null else null
	return tech is Dictionary and bool((tech as Dictionary).get("discovery", false))

## The items a discovery technology waits for: every input of every recipe it unlocks (sorted, deduplicated).
static func discovery_inputs(tech_id: String) -> Array:
	var res: Resource = GameData.TECHNOLOGIES.get(tech_id, null)
	var tech: Variant = res.get("tech") if res != null else null
	if not (tech is Dictionary):
		return []
	var out: Array = []
	for rid in (tech as Dictionary).get("unlocks", []):
		var r: Resource = GameData.RECIPES.get(str(rid), null)
		var recipe: Variant = r.get("recipe") if r != null else null
		if recipe is Dictionary:
			for i in (recipe as Dictionary).get("inputs", []):
				if not out.has(str(i["item"])):
					out.append(str(i["item"]))
	out.sort()
	return out

## What a discovery technology lets the player make: the first output of each recipe it unlocks.
static func discovery_outputs(tech_id: String) -> Array:
	var res: Resource = GameData.TECHNOLOGIES.get(tech_id, null)
	var tech: Variant = res.get("tech") if res != null else null
	var out: Array = []
	if tech is Dictionary:
		for rid in (tech as Dictionary).get("unlocks", []):
			var r: Resource = GameData.RECIPES.get(str(rid), null)
			var recipe: Variant = r.get("recipe") if r != null else null
			if recipe is Dictionary and not ((recipe as Dictionary).get("outputs", []) as Array).is_empty():
				out.append(str(recipe["outputs"][0]["item"]))
	return out

## Every item some discovery technology waits for, as a set.
static func discovery_items() -> Dictionary:
	var out: Dictionary = {}
	for key in GameData.TECHNOLOGIES:
		if is_discovery(str(key)):
			for item in discovery_inputs(str(key)):
				out[item] = true
	return out

## The discovery inputs `player_id` has held (a set); empty for a player who has held none.
func seen_items(player_id: String = "") -> Dictionary:
	return _seen.get(resolve_player(player_id), {})

## Host-only: `player_id` now holds `item_id`. A discovery input is remembered (it counts even after it is
## dropped), and every discovery technology whose inputs have all been held is unlocked: announced like
## finished research, plus a `notice.tech_discovered` system message naming it and what it makes. Returns
## the technologies discovered.
func note_obtained(player_id: String, item_id: String) -> Array:
	if not is_authoritative:
		return []
	if not _discovery_items_built:
		_discovery_items = discovery_items()
		_discovery_items_built = true
	if not _discovery_items.has(item_id):
		return []
	var pid := resolve_player(player_id)
	# A machine with a registry but no local player (a dedicated server) has no one behind an unowned pack:
	# "" would make the notice a broadcast to every client.
	if pid == "" and player_registry != null:
		return []
	# A pack that is no player's (a merchant's stock) discovers nothing.
	if player_registry != null and player_registry.has_method("has_player") and pid != local_player_id() \
			and not player_registry.has_player(pid):
		return []
	var seen: Dictionary = _seen.get(pid, {})
	if seen.has(item_id):
		return []
	seen[item_id] = true
	_seen[pid] = seen
	var found: Array = []
	for key in GameData.TECHNOLOGIES:
		var tid := str(key)
		if not is_discovery(tid) or get_status(tid, pid) != STATE_LOCKED:
			continue
		var ok := true
		for item in discovery_inputs(tid):
			ok = ok and seen.has(item)
		for req in _get_tech_data(tid).get("requires", []):
			ok = ok and is_unlocked(str(req), pid)
		if not ok:
			continue
		_status_for(pid)[tid] = STATE_UNLOCKED
		found.append(tid)
		GameBus.technology_unlocked.emit(tid, pid)
		_emit(_result(tid, true, "discovered", STATE_UNLOCKED, pid))
		GameBus.system_message.emit("notice.tech_discovered", [I18n.ref("tech", tid), _outputs_arg(discovery_outputs(tid))], pid)
	if found.is_empty():
		# Nothing unlocked, but the held input must reach the player's record (it counts after a drop or a reload).
		GameBus.technology_record_changed.emit(pid)
	return found

## The outputs as one message argument that always fits `I18n.MAX_ARG_LEN` (a longer one would make the client
## drop the whole notice for the fallback line): an `I18n.ref` of the item ids that fit, then "…" (Phase 267:
## each client shows the names in its own locale).
static func _outputs_arg(outputs: Array) -> String:
	var ids: Array = []
	for i in outputs.size():
		if I18n.ref("item", ids + [outputs[i], I18n.REF_MORE]).length() > I18n.MAX_ARG_LEN:
			ids.append(I18n.REF_MORE)
			break
		ids.append(str(outputs[i]))
	return I18n.ref("item", ids)

func _on_item_obtained(owner_id: String, item_id: String) -> void:
	note_obtained(owner_id, item_id)

## The wall-clock deadlines for `player_id`, created on first use.
func _deadlines_for(player_id: String) -> Dictionary:
	if not _research_end_at.has(player_id):
		_research_end_at[player_id] = {}
	return _research_end_at[player_id]

# ---------------------------------------------------------------------------
# Research
# ---------------------------------------------------------------------------

## Begin researching a technology for `player_id`: validate prerequisites (every
## `requires` tech must be unlocked FOR THAT PLAYER) and consume the material cost
## from that player's own inventory. On success the status moves to "researching"
## and an auto-complete deadline is scheduled. Never throws.
func begin_research(tech_id: String, player_id: String = "") -> Dictionary:
	var pid := resolve_player(player_id)
	if not GameData.TECHNOLOGIES.has(tech_id):
		return _emit(_result(tech_id, false, "unknown_technology", "", pid))
	var cur := get_status(tech_id, pid)
	if cur == STATE_UNLOCKED:
		return _emit(_result(tech_id, false, "already_unlocked", cur, pid))
	if cur == STATE_RESEARCHING:
		return _emit(_result(tech_id, false, "already_researching", cur, pid))
	# A discovery technology is unlocked by holding its inputs (note_obtained), never researched: a research
	# started on one has no cost and no deadline, so it would sit in "researching" and block the discovery.
	if is_discovery(tech_id):
		return _emit(_result(tech_id, false, "discovery_only", cur, pid))

	var tech := _get_tech_data(tech_id)
	for req in tech.get("requires", []):
		if not is_unlocked(str(req), pid):
			return _emit(_result(tech_id, false, "prerequisite_locked:%s" % str(req), cur, pid))

	# Phase 124 — the point cost is checked before anything is consumed.
	var cost := research_cost(tech_id)
	if get_points(pid) < cost:
		return _emit(_result(tech_id, false, "insufficient_points", cur, pid))

	# Phase 209 — research materials always come from the researcher's own pack (the Phase 140 settlement
	# stockpile source is gone: research is per player and shared only by writing).
	var materials: Array = tech.get("researchMaterials", [])
	var inventory := inventory_for(pid)
	if inventory == null or not inventory.has_method("consume_items"):
		return _emit(_result(tech_id, false, "no_inventory", cur, pid))

	# Availability check for a clear reason before consuming.
	for entry in materials:
		var item_id: String = str(entry.get("item", ""))
		var qty: int = int(entry.get("quantity", 1))
		if inventory.get_item_count(item_id) < qty:
			return _emit(_result(tech_id, false, "missing_materials", cur, pid))

	if not inventory.consume_items(_to_counts(materials)):
		return _emit(_result(tech_id, false, "missing_materials", cur, pid))
	return _start_research(tech_id, tech, cur, pid, cost)

## The shared tail of `begin_research`: the materials are paid, so spend the points and start the clock.
func _start_research(tech_id: String, tech: Dictionary, cur: String, pid: String, cost: int) -> Dictionary:
	_status_for(pid)[tech_id] = STATE_RESEARCHING
	var duration: float = float(tech.get("researchDuration", 0.0))
	if duration > 0.0:
		# Wall-clock seconds, not `Time.get_ticks_msec()`: the deadline is compared
		# against a Unix epoch like every other deadline in the project (Phase 24
		# market listings, Phase 31 trees, Phase 33 respawns). A process-uptime
		# deadline is only meaningful inside the process that scheduled it, which
		# is exactly the kind of value that breaks the moment anything persists it.
		_deadlines_for(pid)[tech_id] = Time.get_unix_time_from_system() + duration
	# After the deadline: the points listeners record and send the tree, which must carry it.
	_set_points(pid, get_points(pid) - cost)
	return _emit(_result(tech_id, true, "", STATE_RESEARCHING, pid))

## Force-complete research now (used by tests and instant research). Only valid
## from the "researching" state. Emits technology_unlocked on success.
func complete_research(tech_id: String, player_id: String = "") -> Dictionary:
	var pid := resolve_player(player_id)
	if not GameData.TECHNOLOGIES.has(tech_id):
		return _emit(_result(tech_id, false, "unknown_technology", "", pid))
	var cur := get_status(tech_id, pid)
	if cur == STATE_UNLOCKED:
		return _emit(_result(tech_id, false, "already_unlocked", cur, pid))
	if cur != STATE_RESEARCHING:
		return _emit(_result(tech_id, false, "not_researching", cur, pid))
	_status_for(pid)[tech_id] = STATE_UNLOCKED
	if _research_end_at.has(pid):
		_research_end_at[pid].erase(tech_id)
	GameBus.technology_unlocked.emit(tech_id, pid)
	return _emit(_result(tech_id, true, "", STATE_UNLOCKED, pid))

func is_unlocked(tech_id: String, player_id: String = "") -> bool:
	return get_status(tech_id, player_id) == STATE_UNLOCKED

# ---------------------------------------------------------------------------
# Learning from writing (Phase 209)
# ---------------------------------------------------------------------------

## Whether `player_id` knows `key` of `kind` ("technology", "station" or "project"), which is what a writer
## must know to write about it. A station recipe is known when it is craftable (its technology, or a
## blueprint); a project when it was learnt from a blueprint or the player can make every crafted material
## it takes (a project with no crafted material is known only from a blueprint).
func knows(kind: String, key: String, player_id: String = "") -> bool:
	var pid := resolve_player(player_id)
	match kind:
		"technology":
			return is_unlocked(key, pid)
		"station":
			return is_recipe_unlocked(key, pid)
		"project":
			if _learnt.get(pid, {}).has(key):
				return true
			var project := ProjectRules.def_of(key)
			return not project.is_empty() and knows_materials(project.get("materials", []), pid)
	return false

## Whether `player_id` can make every crafted material in `materials` ([{ item, quantity }]) by any recipe that
## outputs it. False when none of them is crafted: gathering alone teaches no project.
func knows_materials(materials: Array, player_id: String = "") -> bool:
	var pid := resolve_player(player_id)
	var crafted := 0
	for m: Variant in materials:
		var recipes: Array = _item_recipe.get(str((m as Dictionary).get("item", "")), [])
		if recipes.is_empty():
			continue
		crafted += 1
		if not recipes.any(func(r: String) -> bool: return is_recipe_unlocked(r, pid)):
			return false
	return crafted > 0

## Host-only: `player_id` learns `key` of `kind` by reading. "" on success, else a reason: `unknown`,
## `already_known`, `researching` (a book does not cut short research already paid for) or
## `prerequisite_locked:<tech>` (neither a book nor a station blueprint skips the tree: a blueprint needs what
## its recipe's technology requires, not the technology itself). A technology is unlocked
## and announced like finished research; a recipe or project joins the learnt set. Either way the player's
## record and their client's mirror are updated through the usual research paths.
func learn(kind: String, key: String, player_id: String = "") -> String:
	var pid := resolve_player(player_id)
	match kind:
		"technology":
			if not GameData.TECHNOLOGIES.has(key):
				return "unknown"
			if is_unlocked(key, pid):
				return "already_known"
			if get_status(key, pid) == STATE_RESEARCHING:
				return "researching"
			for req in _get_tech_data(key).get("requires", []):
				if not is_unlocked(str(req), pid):
					return "prerequisite_locked:%s" % str(req)
			_status_for(pid)[key] = STATE_UNLOCKED
			GameBus.technology_unlocked.emit(key, pid)
			_emit(_result(key, true, "learnt", STATE_UNLOCKED, pid))
			return ""
		"station", "project":
			if kind == "station" and not GameData.RECIPES.has(key):
				return "unknown"
			if kind == "project" and ProjectRules.def_of(key).is_empty():
				return "unknown"
			if _learnt.get(pid, {}).has(key) or (kind == "station" and is_recipe_unlocked(key, pid)):
				return "already_known"
			if kind == "station":
				for req in _get_tech_data(get_recipe_tech(key)).get("requires", []):
					if not is_unlocked(str(req), pid):
						return "prerequisite_locked:%s" % str(req)
			if not _learnt.has(pid):
				_learnt[pid] = {}
			_learnt[pid][key] = true
			# Emitted so the host's listener records and pushes the new snapshot (as `apply_statuses` does).
			GameBus.research_points_synced.emit(pid, get_points(pid))
			return ""
	return "unknown"

## Whether a recipe is craftable FOR THIS PLAYER with respect to the technology
## tree. Fail-closed: a recipe that maps to no technology (or an unknown tech)
## returns false.
func is_recipe_unlocked(recipe_id: String, player_id: String = "") -> bool:
	# Phase 209 — a recipe learnt from a blueprint is craftable without its technology.
	if _learnt.get(resolve_player(player_id), {}).has(recipe_id):
		return true
	var tech_id := get_recipe_tech(recipe_id)
	if tech_id == "":
		return false
	return is_unlocked(tech_id, player_id)

## Owning technology key for a recipe, or "" if unmapped. Fabric-derived, so it is
## the same for every player.
func get_recipe_tech(recipe_id: String) -> String:
	return str(_recipe_tech.get(recipe_id, ""))

func get_status(tech_id: String, player_id: String = "") -> String:
	return str(_status_for(resolve_player(player_id)).get(tech_id, STATE_LOCKED))

## One player's status snapshot: every technology's status, plus (Phase 124) the
## research-point balance and the recipes whose first-craft bonus was paid, under
## reserved keys, only when non-empty.
func get_statuses(player_id: String = "") -> Dictionary:
	var pid := resolve_player(player_id)
	var snap := _status_for(pid).duplicate()
	if get_points(pid) > 0:
		snap[POINTS_KEY] = get_points(pid)
	if not _first_crafts.get(pid, {}).is_empty():
		var crafted: Array = _first_crafts[pid].keys()
		crafted.sort()
		snap[CRAFTED_KEY] = crafted
	if not _learnt.get(pid, {}).is_empty():
		var learnt: Array = _learnt[pid].keys()
		learnt.sort()
		snap[LEARNT_KEY] = learnt
	if not _seen.get(pid, {}).is_empty():
		var seen: Array = _seen[pid].keys()
		seen.sort()
		snap[SEEN_KEY] = seen
	var ends: Dictionary = {}
	for tech_id in _deadlines_for(pid):
		if get_status(str(tech_id), pid) == STATE_RESEARCHING:
			ends[tech_id] = float(_deadlines_for(pid)[tech_id])
	if not ends.is_empty():
		snap[ENDS_KEY] = ends
	return snap

## Phase 362 — a `get_statuses` snapshot (or the record holding one) as the owner's client is sent it: the end times
## become the seconds left now. Every path that sends a player its own tree goes through this. A record on disk may hold
## anything under `technology`: what is no table is sent as an empty one.
static func wire_statuses(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var statuses: Dictionary = raw
	if not statuses.has(ENDS_KEY):
		return statuses
	var out := statuses.duplicate()
	out.erase(ENDS_KEY)
	var ends: Variant = statuses[ENDS_KEY]
	if ends is Dictionary:
		var now := Time.get_unix_time_from_system()
		var left: Dictionary = {}
		for tech_id in ends:
			if _is_finite_number(ends[tech_id]):
				left[tech_id] = maxf(0.0, float(ends[tech_id]) - now)
		out[LEFT_KEY] = left
	return out

## Phase 362 — seconds until the research of `tech_id` ends; 0 when it is due or none runs.
func research_seconds_left(tech_id: String, player_id: String = "") -> float:
	var pid := resolve_player(player_id)
	if get_status(tech_id, pid) != STATE_RESEARCHING:
		return 0.0
	return maxf(0.0, float(_deadlines_for(pid).get(tech_id, 0.0)) - Time.get_unix_time_from_system())

## Phase 362 — how far the research of `tech_id` has come, (now - start) / duration in 0..1; -1 when none runs.
func research_progress(tech_id: String, player_id: String = "") -> float:
	var pid := resolve_player(player_id)
	var duration := float(_get_tech_data(tech_id).get("researchDuration", 0.0))
	if duration <= 0.0 or get_status(tech_id, pid) != STATE_RESEARCHING:
		return -1.0
	return clampf(1.0 - research_seconds_left(tech_id, pid) / duration, 0.0, 1.0)

static func _is_finite_number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))

## Phase 362 — when a research restored from `statuses` ends: the record's end time or the wire's seconds left, never
## later than a whole `duration` from now; a snapshot with neither (an older save) starts the clock again.
static func _restored_end(statuses: Dictionary, tech_id: String, duration: float) -> float:
	var now := Time.get_unix_time_from_system()
	var ends: Variant = statuses.get(ENDS_KEY)
	if ends is Dictionary and _is_finite_number(ends.get(tech_id)):
		return minf(float(ends[tech_id]), now + duration)
	var left: Variant = statuses.get(LEFT_KEY)
	if left is Dictionary and _is_finite_number(left.get(tech_id)):
		return now + clampf(float(left[tech_id]), 0.0, duration)
	return now + duration

# ---------------------------------------------------------------------------
# Research points (Phase 124)
# ---------------------------------------------------------------------------

## The point rule table from the fabric (`ResearchPointRule.rules`).
func _rules() -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("ResearchPointRule", null)
	if res != null:
		var v = res.get("rules")
		if v is Dictionary:
			return v
	return DEFAULT_RULES

## Points a source grants by the fabric rule; 0 for an unknown source.
func points_for(source: String) -> int:
	return maxi(0, int(_rules().get(source, 0)))

## A technology's `researchCost` from the fabric (0 for an unknown technology).
func research_cost(tech_id: String) -> int:
	var res: Resource = GameData.TECHNOLOGIES.get(tech_id, null)
	if res == null:
		return 0
	return maxi(0, int(res.get("researchCost")))

func get_points(player_id: String = "") -> int:
	return int(_points.get(resolve_player(player_id), 0))

## The balance ceiling from the fabric (`maxPoints`).
func max_points() -> int:
	return maxi(1, int(_rules().get("maxPoints", DEFAULT_RULES["maxPoints"])))

## Points `player_id` may still earn in the window now open (`windowCap` per `windowSeconds`).
func window_room(player_id: String) -> int:
	var rules := _rules()
	var cap := maxi(0, int(rules.get("windowCap", DEFAULT_RULES["windowCap"])))
	var length := maxf(1.0, float(rules.get("windowSeconds", DEFAULT_RULES["windowSeconds"])))
	var now: float = now_sec.call()
	var w: Dictionary = _window.get(player_id, {})
	if w.is_empty() or now - float(w["start"]) >= length or now < float(w["start"]):
		return cap
	return maxi(0, cap - int(w["earned"]))

func _note_earned(player_id: String, amount: int) -> void:
	var now: float = now_sec.call()
	var length := maxf(1.0, float(_rules().get("windowSeconds", DEFAULT_RULES["windowSeconds"])))
	var w: Dictionary = _window.get(player_id, {})
	if w.is_empty() or now - float(w["start"]) >= length or now < float(w["start"]):
		w = { "start": now, "earned": 0 }
	w["earned"] = int(w["earned"]) + amount
	_window[player_id] = w
	if _window.size() > 1024:
		for k in _window.keys():
			if now - float(_window[k]["start"]) >= length:
				_window.erase(k)

## Host-only: add `amount` points from `source` to `player_id`, held to the balance ceiling and the
## per-window earn cap. A client owns no balance (it mirrors the host's), so its own call changes
## nothing. Returns the points actually granted.
func grant_points(player_id: String, source: String, amount: int) -> int:
	if not is_authoritative or amount <= 0 or not SOURCES.has(source) or not _rules().has(source):
		return 0
	var pid := resolve_player(player_id)
	# Phase 178 — Intelligence scales the points a source earns (1.0 at base 10, so base characters are unchanged).
	if player_registry != null and player_registry.has_method("stat_of"):
		amount = maxi(1, roundi(float(amount) * float(player_registry.stat_of(pid, "researchGainFactor"))))
	var granted := _earn(pid, amount)
	if granted > 0:
		_set_points(pid, get_points(pid) + granted)
	return granted

## Clamp `amount` to the window room and the ceiling, record it against the window, return what counts.
func _earn(pid: String, amount: int) -> int:
	var granted := mini(amount, mini(window_room(pid), max_points() - get_points(pid)))
	if granted <= 0:
		return 0
	_note_earned(pid, granted)
	return granted

## Host-only: a successful craft of `recipe_id` by `player_id` earns the `craft` rule,
## plus the `firstCraftOfRecipe` bonus the first time that player crafts that recipe.
## Returns the points granted. One craft is ONE balance change and so one technology sync.
func note_craft(recipe_id: String, player_id: String = "") -> int:
	if not is_authoritative:
		return 0
	var pid := resolve_player(player_id)
	var amount := points_for("craft")
	var first: bool = not (_first_crafts.get(pid, {}) as Dictionary).has(recipe_id)
	if first:
		amount += points_for("firstCraftOfRecipe")
	if amount <= 0:
		return 0   # a rule table that pays nothing leaves no marker and no sync
	var granted := _earn(pid, amount)
	if granted <= 0:
		return 0   # nothing paid (window or ceiling full): the first-craft bonus stays available
	# The marker is written after the grant is known but before it syncs: the sync records a snapshot.
	if first:
		if not _first_crafts.has(pid):
			_first_crafts[pid] = {}
		_first_crafts[pid][recipe_id] = true
	_set_points(pid, get_points(pid) + granted)
	return granted

func _set_points(player_id: String, points: int) -> void:
	var clamped := maxi(0, points)
	if clamped == get_points(player_id) and _points.has(player_id):
		return
	_points[player_id] = clamped
	GameBus.research_points_synced.emit(player_id, clamped)

## Return the structured `tech` json field for a technology (or {} if malformed).
## Public so the UI slice can render cost / duration / prerequisite edges.
func get_tech_data(tech_id: String) -> Dictionary:
	return _get_tech_data(tech_id)

## Restore one player's status from a persisted snapshot (ignores unknown tech
## keys). A tech restored mid-research resumes its clock (Phase 362, `_restored_end`).
func apply_statuses(statuses: Dictionary, player_id: String = "") -> void:
	var pid := resolve_player(player_id)
	var bucket := _status_for(pid)
	for tech_id in statuses:
		if GameData.TECHNOLOGIES.has(tech_id):
			bucket[tech_id] = str(statuses[tech_id])
	# Phase 124 — a snapshot without the reserved keys (a legacy save) restores 0 / none.
	var points_v: Variant = statuses.get(POINTS_KEY, 0)
	_points[pid] = clampi(int(points_v), 0, max_points()) if (points_v is int or points_v is float) else 0
	var crafted: Dictionary = {}
	var crafted_v: Variant = statuses.get(CRAFTED_KEY, [])
	if crafted_v is Array:
		for recipe_id in crafted_v:
			# Bounded to the recipes the fabric knows: a stray entry is dropped, not stored.
			if GameData.RECIPES.has(str(recipe_id)):
				crafted[str(recipe_id)] = true
	_first_crafts[pid] = crafted
	# Phase 209 — bounded the same way: only recipes and projects the fabric knows.
	var learnt: Dictionary = {}
	var learnt_v: Variant = statuses.get(LEARNT_KEY, [])
	if learnt_v is Array:
		for key in learnt_v:
			if GameData.RECIPES.has(str(key)) or not ProjectRules.def_of(str(key)).is_empty():
				learnt[str(key)] = true
	_learnt[pid] = learnt
	# Phase 260 — bounded to the items some discovery technology waits for.
	var seen: Dictionary = {}
	var seen_v: Variant = statuses.get(SEEN_KEY, [])
	if seen_v is Array:
		var wanted := discovery_items()
		for item in seen_v:
			if wanted.has(str(item)):
				seen[str(item)] = true
	_seen[pid] = seen
	_research_end_at[pid] = {}
	# Re-schedule auto-completion for any tech restored mid-research so it does not
	# stay stuck in "researching" forever after a reload.
	for tech_id in bucket:
		if bucket[tech_id] == STATE_RESEARCHING:
			var duration: float = float(_get_tech_data(tech_id).get("researchDuration", 0.0))
			if duration > 0.0:
				_deadlines_for(pid)[tech_id] = _restored_end(statuses, str(tech_id), duration)
	# Emitted last: the host's listener records a snapshot of the now-complete state.
	GameBus.research_points_synced.emit(pid, int(_points[pid]))

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

## Host-local research request (the UI or any host-side system): resolved against
## the local player's own inventory. A CLIENT does not resolve research at all — it
## owns no records, so it forwards an intent to the host, which is the only machine
## that can mutate a player's persisted tree.
func _on_research_requested(tech_id: String) -> void:
	if not is_authoritative:
		GameBus.research_intent.emit(tech_id, "")
		return
	begin_research(tech_id, local_player_id())

## A research intent carrying a researcher. On the host this is the resolved path
## (the networking slice re-emits an inbound intent with the identity it bound to
## that connection). On a client the same signal is the OUTBOUND one — networking
## forwards it and this slice must not also resolve it locally.
func _on_research_intent(tech_id: String, player_id: String) -> void:
	if not is_authoritative:
		return
	begin_research(tech_id, player_id if player_id != "" else local_player_id())

## Auto-complete any research whose deadline has elapsed. Deadlines are wall-clock
## Unix seconds, so they are compared against the same clock they were set from.
##
## A CLIENT does not tick at all. `apply_statuses` re-arms a deadline for any status
## restored mid-research (see above), and on a client that timer must not fire: the
## host owns completion and pushes the finished status back through
## `own_state_synced`. Without this guard the client unlocks the technology on its own
## clock — a status the host never granted, and the "a client never resolves a repair
## or research locally" rule broken.
func _tick_research() -> void:
	if not is_authoritative:
		return
	var now := Time.get_unix_time_from_system()
	var due: Array = []
	for pid in _research_end_at:
		for tech_id in _research_end_at[pid]:
			if now >= float(_research_end_at[pid][tech_id]):
				due.append([str(pid), str(tech_id)])
	for entry in due:
		complete_research(str(entry[1]), str(entry[0]))

## Build the recipe -> technology reverse index from every technology's unlocks.
func _build_recipe_index() -> void:
	for tech_key in GameData.TECHNOLOGIES:
		var tech := _get_tech_data(tech_key)
		for recipe_id in tech.get("unlocks", []):
			_recipe_tech[str(recipe_id)] = tech_key
	for recipe_id in GameData.RECIPES:
		var recipe: Variant = GameData.RECIPES[recipe_id].get("recipe")
		if recipe is Dictionary:
			for out: Variant in recipe.get("outputs", []):
				if out is Dictionary:
					var item := str(out.get("item", ""))
					if not _item_recipe.has(item):
						_item_recipe[item] = []
					if not (_item_recipe[item] as Array).has(str(recipe_id)):
						_item_recipe[item].append(str(recipe_id))

## Return the structured `tech` json field for a technology, or {} if malformed.
func _get_tech_data(tech_id: String) -> Dictionary:
	var res: Resource = GameData.TECHNOLOGIES.get(tech_id, null)
	if res == null:
		return {}
	var v = res.get("tech")
	if v is Dictionary:
		return v
	if v is String and v != "":
		var parsed = JSON.parse_string(v)
		if parsed is Dictionary:
			return parsed
	return {}

## Collapse a [{ item, quantity }] list into a { item: quantity } map.
func _to_counts(entries: Array) -> Dictionary:
	var counts: Dictionary = {}
	for entry in entries:
		var item_id: String = str(entry.get("item", ""))
		var qty: int = int(entry.get("quantity", 1))
		counts[item_id] = counts.get(item_id, 0) + qty
	return counts

func _result(tech_id: String, success: bool, reason: String, status: String, player_id: String) -> Dictionary:
	return { "tech_id": tech_id, "success": success, "reason": reason, "status": status, "player_id": player_id }

func _emit(result: Dictionary) -> Dictionary:
	GameBus.research_resolved.emit(result)
	return result
