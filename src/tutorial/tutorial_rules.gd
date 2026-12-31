extends RefCounted
## Tutorial rules (Phase 186) — pure functions over the fabric step table (`GameData.TUTORIALS["Tutorial"]`,
## Phase 184). Steps are dictionaries `{ id, chapter, inputs, requires, trigger }`, in fabric order; `state` is
## `{ enabled: bool, done: Array, dismissed: Array }` (see `TutorialState`).

## The fabric step list, or [] with no fabric.
static func steps() -> Array:
	var res: Resource = GameData.TUTORIALS.get("Tutorial", null)
	return Array(res.get("steps")) if res != null else []

static func _has(list: Variant, id: String) -> bool:
	return list is Array and (list as Array).has(id)

## Every step, in fabric order, that is not done or dismissed and whose `requires` are all done or dismissed. Empty when the
## tutorial is off. The first is the card; an event may complete any of them, so a player who does the second
## thing first is not stuck on the first.
static func eligible(state: Dictionary, table: Array = []) -> Array:
	var out: Array = []
	if not bool(state.get("enabled", true)):
		return out
	for s in (table if not table.is_empty() else steps()):
		var id := str(s["id"])
		if _has(state.get("done"), id) or _has(state.get("dismissed"), id):
			continue
		var ready := true
		for r in s["requires"]:
			# A dismissed step no longer holds back the steps after it.
			if not _has(state.get("done"), str(r)) and not _has(state.get("dismissed"), str(r)):
				ready = false
				break
		if ready:
			out.append(s)
	return out

## The step on the card: the first eligible one, `{}` when the tutorial is off or nothing is left.
static func next_step(state: Dictionary, table: Array = []) -> Dictionary:
	var e := eligible(state, table)
	return e[0] if not e.is_empty() else {}

## True when the event `kind` with `params` completes `step`'s trigger. Count-based triggers
## (`moved_metres`, `item_gathered`) compare the event's running `metres` / `count` with the trigger's.
## `tags` lists the tags the event's subject carries (an item or creature key matches by itself).
static func event_completes(step: Dictionary, kind: String, params: Dictionary) -> bool:
	var t: Dictionary = step["trigger"]
	if str(t["kind"]) != kind:
		return false
	match kind:
		"moved_metres":
			return float(params.get("metres", 0.0)) >= float(t["metres"])
		"item_gathered":
			return _subject_matches(t, params) and int(params.get("count", 0)) >= int(t["count"])
		"item_crafted", "creature_killed":
			return _subject_matches(t, params) and (t.has("item") or t.has("tag") or t.has("creature"))
		"station_placed":
			return str(params.get("type", "")) == str(t["type"])
		"window_opened":
			return str(params.get("window", "")) == str(t["window"])
		"item_equipped":
			return str(params.get("slot", "")) == str(t["slot"])
		"technology_researched":
			return str(params.get("technology", "")) == str(t["technology"])
		"tool_held":
			return str(params.get("work", "")) == str(t["work"])
		"piece_placed":
			return str(params.get("pieceKind", "")) == str(t["pieceKind"])
	return true

static func _subject_matches(t: Dictionary, params: Dictionary) -> bool:
	var subject := str(params.get("item", params.get("creature", "")))
	var tags: Array = params.get("tags", [])
	if t.has("item"):
		return subject == str(t["item"])
	if t.has("creature"):
		return subject == str(t["creature"])
	return tags.has(str(t.get("tag", "")))

## Progress per chapter: `{ chapter: { done: n, total: n } }`, chapters in fabric order of first use.
static func progress(state: Dictionary, table: Array = []) -> Dictionary:
	var out := {}
	for s in (table if not table.is_empty() else steps()):
		var c := str(s["chapter"])
		if not out.has(c):
			out[c] = { "done": 0, "total": 0 }
		out[c]["total"] += 1
		if _has(state.get("done"), str(s["id"])):
			out[c]["done"] += 1
	return out

## True when every step of `chapter` is done.
static func chapter_done(state: Dictionary, chapter: String, table: Array = []) -> bool:
	var p: Dictionary = progress(state, table).get(chapter, { "done": 0, "total": 1 })
	return int(p["done"]) >= int(p["total"])

## Phase 369 — the trigger kinds a player's state can show (`facts_complete` reads them), so a step met before it
## came up is passed when it does; and the kinds only an event can show (one-off actions: walking, a window opened, a
## kill, a chat line…), which complete only while their step is eligible. Every fabric trigger kind is in exactly
## one list (the suite checks).
const FACT_KINDS := [
	"item_gathered", "item_crafted", "station_placed", "bed_placed", "shelter_complete", "item_equipped",
	"waystone_discovered", "skill_tier_up", "technology_researched", "tool_held", "block_selected", "piece_placed",
]
const EVENT_ONLY_KINDS := [
	"moved_metres", "camera_turned", "jumped", "window_opened", "hotbar_bound", "creature_killed",
	"carcass_harvested", "respawned", "chat_sent", "project_started", "project_contributed",
	"chest_stored",
]

## True when what the player already has satisfies `step` without the event: `facts` is
## `{ items: { key: count }, tags: { key: [tag…] }, stations: [type…], placed: [item…] (the items those stations were
## placed from, Phase 404: what stands was crafted), bed: bool, shelter: bool, slots: [slot…],
## technologies: [key…], waystones: bool, tier_up: bool, works: [work…] (what the item in the hand can do), block: bool (a
## block's box is selected), pieces: [piece kind…] (what a player built by the bed) }`. Only the FACT_KINDS are checked; an event-only step is
## never met by facts.
static func facts_complete(step: Dictionary, facts: Dictionary) -> bool:
	var t: Dictionary = step["trigger"]
	var items: Dictionary = facts.get("items", {})
	var tags: Dictionary = facts.get("tags", {})
	match str(t["kind"]):
		"item_gathered":
			var held := 0
			for key in items:
				if _subject_matches(t, { "item": str(key), "tags": tags.get(key, []) }):
					held += maxi(0, int(items[key]))
			return held >= maxi(1, int(t.get("count", 1)))
		"item_crafted":
			for key in items:
				if int(items[key]) > 0 and _subject_matches(t, { "item": str(key), "tags": tags.get(key, []) }):
					return true
			for key in facts.get("placed", []):
				if _subject_matches(t, { "item": str(key), "tags": tags.get(key, []) }):
					return true
		"station_placed":
			return (facts.get("stations", []) as Array).has(str(t["type"]))
		"bed_placed":
			return bool(facts.get("bed", false))
		"shelter_complete":
			return bool(facts.get("shelter", false))
		"item_equipped":
			return (facts.get("slots", []) as Array).has(str(t["slot"]))
		"waystone_discovered":
			return bool(facts.get("waystones", false))
		"skill_tier_up":
			return bool(facts.get("tier_up", false))
		"technology_researched":
			return (facts.get("technologies", []) as Array).has(str(t["technology"]))
		"tool_held":
			return (facts.get("works", []) as Array).has(str(t["work"]))
		"block_selected":
			return bool(facts.get("block", false))
		"piece_placed":
			return (facts.get("pieces", []) as Array).has(str(t["pieceKind"]))
	return false

## Phase 402 — the steps a saved tutorial has behind it without knowing: every step a done one requires that is neither
## done nor dismissed (steps the fabric added before one the player had finished). In fabric order.
static func implied_ids(state: Dictionary, table: Array = []) -> Array:
	var tbl: Array = table if not table.is_empty() else steps()
	var behind := {}
	for i in range(tbl.size() - 1, -1, -1):   # a step requires only earlier ones
		var id := str(tbl[i]["id"])
		if behind.has(id) or _has(state.get("done"), id):
			for r in tbl[i]["requires"]:
				behind[str(r)] = true
	return tbl.map(func(s: Dictionary) -> String: return str(s["id"])).filter(func(id: String) -> bool:
		return behind.has(id) and not _has(state.get("done"), id) and not _has(state.get("dismissed"), id))

## Phase 369 — the eligible steps `facts` already meet, then the steps that become eligible once those are done and
## are met too, and so on: the run of met steps a player passes in one go. In the order they are passed; `state` is
## not changed.
static func met_ids(state: Dictionary, facts: Dictionary, table: Array = []) -> Array:
	var tbl: Array = table if not table.is_empty() else steps()
	var st := state.duplicate()
	st["done"] = (state.get("done", []) as Array).duplicate()
	var out: Array = []
	var progressed := true
	while progressed:
		progressed = false
		for s in eligible(st, tbl):
			if facts_complete(s, facts):
				(st["done"] as Array).append(str(s["id"]))
				out.append(str(s["id"]))
				progressed = true
	return out

## The step ids already satisfied by `facts`, plus every step they require (a later step done means the
## earlier ones were). In fabric order.
static func ids_satisfied(facts: Dictionary, table: Array = []) -> Array:
	var tbl: Array = table if not table.is_empty() else steps()
	var by_id := {}
	for s in tbl:
		by_id[str(s["id"])] = s
	var done := {}
	var pending: Array = []
	for s in tbl:
		if facts_complete(s, facts):
			pending.append(str(s["id"]))
	while not pending.is_empty():
		var id: String = pending.pop_back()
		if done.has(id):
			continue
		done[id] = true
		for r in by_id[id]["requires"]:
			pending.append(str(r))
	var out: Array = []
	for s in tbl:
		if done.has(str(s["id"])):
			out.append(str(s["id"]))
	return out

## The step ids a recorded event `history` (`[{ kind, params }]`, oldest first) would complete, in the order the
## tutorial offers them: events are replayed in passes until nothing more completes, with movement and
## gathers summed over the whole history. The playtest bot uses it to check its own session.
static func replay(history: Array, table: Array = []) -> Array:
	var tbl: Array = table if not table.is_empty() else steps()
	var metres := 0.0
	var by_item := {}
	var by_tag := {}
	for ev in history:
		var p: Dictionary = ev["params"]
		if str(ev["kind"]) == "moved_metres":
			metres += float(p.get("metres", 0.0))
		elif str(ev["kind"]) == "item_gathered":
			var n := int(p.get("count", 1))
			by_item[str(p.get("item", ""))] = int(by_item.get(str(p.get("item", "")), 0)) + n
			for tg in p.get("tags", []):
				by_tag[str(tg)] = int(by_tag.get(str(tg), 0)) + n
	var state := { "enabled": true, "done": [], "dismissed": [] }
	var progressed := true
	while progressed:
		progressed = false
		for ev in history:
			var kind := str(ev["kind"])
			for step in eligible(state, tbl):
				var p: Dictionary = (ev["params"] as Dictionary).duplicate()
				if kind == "moved_metres":
					p["metres"] = metres
				elif kind == "item_gathered":
					var t: Dictionary = step["trigger"]
					p["count"] = int(by_item.get(str(t["item"]), 0)) if t.has("item") else int(by_tag.get(str(t.get("tag", "")), 0))
				if event_completes(step, kind, p):
					(state["done"] as Array).append(str(step["id"]))
					progressed = true
	return state["done"]
