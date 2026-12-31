extends "res://src/tests/test_support.gd"
## Phase 186 — the first-steps tutorial at runtime: the pure rules over the fabric steps, event completion for
## every trigger kind, the saved state, the veteran seeding, and that the slice only listens.

const Rules := preload("res://src/tutorial/tutorial_rules.gd")
const State := preload("res://src/tutorial/tutorial_state.gd")
const TutorialSlice := preload("res://src/tutorial/tutorial_slice.gd")
const TutorialWiring := preload("res://src/tutorial/tutorial_wiring.gd")

const FIXTURE := "user://test_tutorial_settings.json"

func register() -> void:
	_run_test("tutorial runtime: next_step follows fabric order and requires, skips done and dismissed, and is empty when off", _test_next_step)
	_run_test("tutorial runtime: each trigger kind completes its step from a synthetic event and an unrelated one completes nothing", _test_events)
	_run_test("tutorial runtime: done and dismissed survive a reload; a corrupt or missing file is tutorial on, nothing done", _test_state_file)
	_run_test("tutorial runtime: a fixture player with a tool, a station and a bed starts with those steps done", _test_veteran)
	_run_test("tutorial runtime: the slice completes only the current step, counts metres and gathers, and restart resets", _test_slice)
	_run_test("tutorial runtime: replaying a session history completes the steps its events would", _test_replay)
	_run_test("tutorial runtime: the removed UI instructions are gone and no catalog key outside tutorial.* and controls.* instructs", _test_catalog_audit)
	_run_test("tutorial runtime: the card shows the step, the player's keys and the controls, and hides when the tutorial is off", _test_card)
	_run_test("tutorial runtime: the slice sends no intent and no network message", _test_listens_only)
	_run_test("tutorial runtime: every event kind the wiring notes is a fabric trigger kind", _test_wiring_kinds)
	_run_test("tutorial runtime: smithing researched before its step is passed when the step comes up (Phase 369)", _test_met_before_eligible)
	_run_test("tutorial runtime: two met steps in a row both complete and an unmet step stays current (Phase 369)", _test_met_run)
	_run_test("tutorial runtime: every trigger kind is a fact kind or listed event-only, never both (Phase 369)", _test_fact_kinds_audit)
	_run_test("tutorial runtime: a peer's finished research reaches its own tutorial, before or after its step (#976)", _test_peer_research)
	_run_test("tutorial runtime: a record, a pack and the stations near the player give the step facts (Phase 369)", _test_facts_of)

func _fresh() -> Dictionary:
	return State.fresh()

func _test_next_step() -> void:
	var st := _fresh()
	assert_eq(str(Rules.next_step(st)["id"]), "move", "the first step is the first in the fabric")
	(st["done"] as Array).append("move")
	var nxt := str(Rules.next_step(st)["id"])
	assert_eq(nxt, "jump", "then the next whose requires are done")
	(st["dismissed"] as Array).append("jump")
	assert_true(str(Rules.next_step(st)["id"]) != "jump", "a dismissed step is never returned")
	# Dismissing a step must not strand the steps that require it.
	var skipped := { "enabled": true, "done": [], "dismissed": ["move"] }
	var ids: Array = Rules.eligible(skipped).map(func(x: Dictionary) -> String: return str(x["id"]))
	assert_true(ids.has("jump") and ids.has("pick_branch") and not ids.has("move"), "a dismissed step unlocks the steps after it")
	# A step whose requires are not done is never offered.
	var offered := {}
	for i in 60:
		var s := Rules.next_step(st)
		if s.is_empty():
			break
		offered[str(s["id"])] = true
		for r in s["requires"]:
			assert_true((st["done"] as Array).has(str(r)), "%s is offered only after %s" % [s["id"], r])
		(st["done"] as Array).append(str(s["id"]))
	assert_true(offered.has("place_bed") and Rules.next_step(st).is_empty(), "the whole table is walked, then nothing is left")
	var off := _fresh()
	off["enabled"] = false
	assert_true(Rules.next_step(off).is_empty(), "nothing is returned when the tutorial is off")
	var prog := Rules.progress(st)
	assert_true(Rules.chapter_done(st, "gathering") and not Rules.chapter_done(st, "moving"), "a chapter is done when all its steps are (jump was dismissed)")
	assert_eq(int(prog["moving"]["done"]), int(prog["moving"]["total"]) - 1, "chapter progress counts done steps")

func _step(id: String) -> Dictionary:
	for s in Rules.steps():
		if str(s["id"]) == id:
			return s
	return {}

func _test_events() -> void:
	var cases := [
		["move", "moved_metres", { "metres": 12.0 }, { "metres": 2.0 }],
		["jump", "jumped", {}, {}],
		["look", "camera_turned", {}, {}],
		["pick_branch", "item_gathered", { "item": "Branch", "count": 1 }, { "item": "LooseStone", "count": 1 }],
		["pick_stone", "item_gathered", { "item": "LooseStone", "count": 1 }, { "item": "Branch", "count": 1 }],
		["craft_axe", "item_crafted", { "item": "StoneAxe", "tags": ["axe"] }, { "item": "StonePick", "tags": ["pick"] }],
		["dig", "item_gathered", { "item": "Soil", "tags": ["material"], "count": 1 }, { "item": "Ferrite", "tags": ["material"], "count": 1 }],
		["mine_stone", "item_gathered", { "item": "Ferrite", "tags": ["material", "rock"], "count": 1 }, { "item": "Soil", "tags": ["material"], "count": 1 }],
		["craft_knife", "item_crafted", { "item": "StoneKnife", "tags": [] }, { "item": "StoneAxe", "tags": ["axe"] }],
		["chop", "item_gathered", { "item": "Thornwood", "count": 4 }, { "item": "Thornwood", "count": 3 }],
		["place_bench", "station_placed", { "type": "carpentry bench" }, { "type": "forge" }],
		["controls", "window_opened", { "window": "controls" }, { "window": "map" }],
		["hotbar", "hotbar_bound", {}, {}],
		["equip_weapon", "item_equipped", { "slot": "MainHand" }, { "slot": "Head" }],
		["kill", "creature_killed", { "creature": "x", "tags": ["creature"] }, { "creature": "x", "tags": [] }],
		["harvest", "carcass_harvested", {}, {}],
		["craft_bed", "item_crafted", { "item": "Bed" }, { "item": "Plank" }],
		["craft_tool", "item_crafted", { "item": "FerritePick", "tags": ["pick"] }, { "item": "Bed", "tags": [] }],
		["place_bed", "bed_placed", {}, {}],
		["build_shelter", "shelter_complete", {}, {}],
		["respawn", "respawned", {}, {}],
		["waystone", "waystone_discovered", {}, {}],
		["tier_up", "skill_tier_up", {}, {}],
		["research_carpentry", "technology_researched", { "technology": "TechBasicCarpentry" }, { "technology": "TechBasicSmithing" }],
		["chat", "chat_sent", {}, {}],
		["start_project", "project_started", {}, {}],
		["contribute_project", "project_contributed", {}, {}],
	]
	var kinds := {}
	for c in cases:
		var step := _step(str(c[0]))
		assert_true(not step.is_empty(), "the %s step exists" % c[0])
		kinds[str(c[1])] = true
		assert_true(Rules.event_completes(step, str(c[1]), c[2]), "%s: a matching %s event completes it" % [c[0], c[1]])
		assert_false(Rules.event_completes(step, "never_a_kind", c[2]), "%s: an unrelated kind completes nothing" % c[0])
		if not (c[3] as Dictionary).is_empty() or str(c[1]) in ["moved_metres", "item_gathered"]:
			assert_false(Rules.event_completes(step, str(c[1]), c[3]), "%s: the wrong subject completes nothing" % c[0])
	var fabric_kinds: Dictionary = GameData.TUTORIALS["Tutorial"].get("triggerKinds")
	for k in fabric_kinds:
		assert_true(kinds.has(str(k)), "the trigger kind %s is covered" % k)

func _test_state_file() -> void:
	var st := _fresh()
	st["enabled"] = false
	(st["done"] as Array).append_array(["move", "jump"])
	(st["dismissed"] as Array).append("look")
	assert_true(State.save_state(st, FIXTURE), "the state is written")
	var back := State.load_state(FIXTURE)
	assert_eq(back["enabled"], false, "the toggle survives")
	assert_eq(back["done"], ["move", "jump"], "the done set survives")
	assert_eq(back["dismissed"], ["look"], "the dismissed set survives")
	# The locale beside it is kept.
	var f := FileAccess.open(FIXTURE, FileAccess.WRITE)
	f.store_string(JSON.stringify({ "locale": "pt_BR", "tutorial": { "done": ["move"] } }))
	f.close()
	State.save_state(back, FIXTURE)
	assert_eq(JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))["locale"], "pt_BR", "saving keeps the locale")
	for junk in ["{not json", "[]", "{\"tutorial\": 5}", "{\"tutorial\": {\"done\": \"x\", \"enabled\": 3}}"]:
		var g := FileAccess.open(FIXTURE, FileAccess.WRITE)
		g.store_string(junk)
		g.close()
		var loaded := State.load_state(FIXTURE)
		assert_true(loaded["enabled"] == true and (loaded["done"] as Array).is_empty() and (loaded["dismissed"] as Array).is_empty(),
			"corrupt file %s loads as on and nothing done" % junk)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))
	assert_eq(State.load_state(FIXTURE), State.fresh(), "a missing file loads as on and nothing done")

func _test_veteran() -> void:
	var facts := {
		"items": { "FerritePick": 1, "Bed": 0 },
		"tags": { "FerritePick": ["pick"] },
		"stations": ["forge", "carpentry bench"],
		"bed": true, "kills": 0, "slots": [], "technologies": [],
	}
	var ids: Array = Rules.ids_satisfied(facts)
	for want in ["craft_tool", "place_forge", "place_bench", "place_bed"]:
		assert_true(ids.has(want), "%s is already done for a veteran" % want)
	assert_true(ids.has("craft_planks") and ids.has("move") and ids.has("chop"), "and so is everything those steps require")
	assert_false(ids.has("kill"), "a step the save does not show stays open")
	assert_eq(Rules.ids_satisfied({}), [], "a new player has nothing done")

func _test_slice() -> void:
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	assert_eq(sl.note_event("jumped"), "", "a step that is not on the card does not complete")
	assert_eq(sl.note_event("moved_metres", { "metres": 6.0 }), "", "six metres is not enough")
	assert_eq(sl.note_event("moved_metres", { "metres": 6.0 }), "move", "the metres add up to the step")
	assert_eq(sl.current_step()["id"], "jump", "then the next card")
	assert_eq(sl.note_event("item_gathered", { "item": "Branch", "tags": [], "count": 1 }), "pick_branch", "a picked-up branch completes pick_branch")
	assert_eq(sl.note_event("window_opened", { "window": "crafting" }), "", "crafting waits for the stone as well")
	assert_eq(sl.note_event("item_gathered", { "item": "LooseStone", "tags": [], "count": 1 }), "pick_stone", "a loose stone completes pick_stone")
	assert_eq(sl.note_event("item_gathered", { "item": "Thornwood", "tags": ["material"], "count": 2 }), "", "two of four Thornwood is not enough")
	assert_eq(sl.note_event("item_gathered", { "item": "Granite", "tags": ["material"], "count": 5 }), "", "another item does not count toward Thornwood")
	assert_eq(sl.note_event("window_opened", { "window": "crafting" }), "crafting", "then the crafting window completes crafting")
	assert_eq(sl.note_event("item_crafted", { "item": "StoneAxe", "tags": ["axe"] }), "craft_axe", "a stone axe completes craft_axe")
	assert_eq(sl.note_event("item_gathered", { "item": "Thornwood", "tags": ["material"], "count": 2 }), "chop", "the Thornwood adds up to chop")
	sl.dismiss_current()
	assert_true(sl.current_step()["id"] != "jump", "dismissing moves on")
	sl.set_enabled(false)
	assert_true(sl.current_step().is_empty(), "off shows nothing")
	assert_eq(sl.note_event("camera_turned"), "", "and completes nothing")
	sl.set_enabled(true)
	sl.restart()
	assert_eq(sl.current_step()["id"], "move", "restart starts over")
	assert_true((State.load_state(FIXTURE)["done"] as Array).is_empty(), "and saves it")
	sl.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

func _test_listens_only() -> void:
	var sent := []
	var a := func(_x: Variant = null, _y: Variant = null, _z: Variant = null) -> void: sent.append(1)
	GameBus.craft_intent.connect(a)
	GameBus.chat_intent.connect(a)
	GameBus.settlement_intent.connect(a)
	GameBus.bed_place_intent.connect(a)
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	for kind in ["jumped", "camera_turned", "window_opened", "chat_sent", "respawned"]:
		sl.note_event(kind, { "window": "controls" })
	sl.dismiss_current()
	sl.restart()
	assert_true(sent.is_empty(), "the slice emitted no intent")
	for src in ["tutorial_slice.gd", "tutorial_rules.gd", "tutorial_state.gd"]:
		var text := FileAccess.get_file_as_string("res://src/tutorial/" + src)
		assert_false(text.contains("_intent.emit") or text.contains("send_") or text.contains("_broadcast"), "%s names no intent or network call" % src)
	GameBus.craft_intent.disconnect(a)
	GameBus.chat_intent.disconnect(a)
	GameBus.settlement_intent.disconnect(a)
	GameBus.bed_place_intent.disconnect(a)
	sl.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

## Keys whose instruction moved into a tutorial step (Phase 186).
const REMOVED := ["hotbar.empty", "hotbar.more", "map.hint", "map.hint_tip", "chat.placeholder"]
const VERBS_EN := ["click", "right-click", "middle-click", "drag", "press", "hold", "scroll"]
const VERBS_PT := ["clique", "clicar", "arraste", "arrastar", "pressione", "pressionar", "segure", "segurar", "role ", "rolar", "botão direito", "botão do meio"]

func _test_catalog_audit() -> void:
	var cats: Dictionary = I18nScript.parse_csv("res://locale/ui.csv")["catalog"]
	for col in ["en", "pt_BR"]:
		for k in REMOVED:
			assert_false((cats[col] as Dictionary).has(k), "%s is gone from the %s column" % [k, col])
		for k in cats[col]:
			if str(k).begins_with("tutorial.") or str(k).begins_with("controls."):
				continue
			var text := str(cats[col][k]).to_lower()
			for v in (VERBS_EN if col == "en" else VERBS_PT):
				assert_false(_has_word(text, v), "%s (%s) has no instruction verb '%s'" % [k, col, v])
	for k in ["tutorial.dismiss", "tutorial.turn_off", "tutorial.done", "tutorial.counter"]:
		assert_true((cats["en"] as Dictionary).has(k) and (cats["pt_BR"] as Dictionary).has(k), "%s is in both columns" % k)

func _has_word(text: String, word: String) -> bool:
	var i := text.find(word)
	while i >= 0:
		var before := text[i - 1] if i > 0 else " "
		var end := i + word.length()
		var after := text[end] if end < text.length() else " "
		if not ("a" <= before and before <= "z") and not ("a" <= after and after <= "z"):
			return true
		i = text.find(word, i + 1)
	return false

func _test_card() -> void:
	const Card := preload("res://src/tutorial/tutorial_card.gd")
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	var card := Card.new()
	add_child(card)
	card.bind(sl)
	assert_true(card.visible, "a new player sees a card")
	assert_true(card._title.text != "" and card._title.text != "tutorial.move.title", "with the step's title")
	assert_true(card._counter.text.contains("1"), "and the step counter")
	var keys := Card.keys_for(sl.current_step(), UiSlice.controls_rows())
	assert_true(keys.contains("WASD"), "the move step names the player's move keys (%s)" % keys)
	assert_true(card._body.text.contains("WASD"), "the card body carries them")
	sl.set_enabled(false)
	assert_false(card.visible, "turning the tutorial off hides the card at once")
	sl.set_enabled(true)
	sl.free()
	card.free()
	Card.active = null
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

func _test_replay() -> void:
	var history := [
		{ "kind": "item_gathered", "params": { "item": "Branch", "tags": [], "count": 2 } },
		{ "kind": "item_gathered", "params": { "item": "LooseStone", "tags": [], "count": 1 } },
		{ "kind": "window_opened", "params": { "window": "crafting" } },
		{ "kind": "item_crafted", "params": { "item": "StoneAxe", "tags": ["axe"] } },
		{ "kind": "item_gathered", "params": { "item": "Thornwood", "tags": ["material"], "count": 3 } },
		{ "kind": "item_gathered", "params": { "item": "Thornwood", "tags": ["material"], "count": 2 } },
		{ "kind": "moved_metres", "params": { "metres": 4.0 } },
		{ "kind": "moved_metres", "params": { "metres": 7.0 } },
		{ "kind": "jumped", "params": {} },
		{ "kind": "camera_turned", "params": {} },
	]
	var done: Array = Rules.replay(history)
	for want in ["move", "jump", "look", "pick_branch", "pick_stone", "crafting", "craft_axe", "chop"]:
		assert_true(done.has(want), "%s completes from the recorded session" % want)
	assert_false(done.has("kill"), "a step with no matching event stays open")
	assert_eq(Rules.replay([]), [], "an empty session completes nothing")

## The wiring's literal `_note("kind")` calls must name fabric trigger kinds: a typo there completes no
## step, and the synthetic-event tests above feed the slice directly, past the wiring.
func _test_wiring_kinds() -> void:
	var src := FileAccess.get_file_as_string("res://src/tutorial/tutorial_wiring.gd")
	var re := RegEx.create_from_string("_note\\(\"([a-z_]+)\"")
	var fabric_kinds: Dictionary = GameData.TUTORIALS["Tutorial"].get("triggerKinds")
	var found := re.search_all(src)
	assert_true(found.size() > 5, "the wiring's noted kinds are found")
	for m: RegExMatch in found:
		assert_true(fabric_kinds.has(m.get_string(1)), "the wiring notes %s, a fabric trigger kind" % m.get_string(1))

## The ids `id` requires, directly or through other steps (not `id` itself), in fabric order.
func _requires_closure(id: String) -> Array:
	var by_id := {}
	for s in Rules.steps():
		by_id[str(s["id"])] = s
	var seen := {}
	var pending: Array = (by_id[id]["requires"] as Array).duplicate()
	while not pending.is_empty():
		var r := str(pending.pop_back())
		if seen.has(r):
			continue
		seen[r] = true
		pending.append_array(by_id[r]["requires"])
	var out: Array = []
	for s in Rules.steps():
		if seen.has(str(s["id"])):
			out.append(str(s["id"]))
	return out

func _slice_with(done: Array) -> TutorialSlice:
	var sl := TutorialSlice.new()
	sl.path = FIXTURE
	add_child(sl)
	sl.mark_done_silently(done)
	return sl

func _drop(sl: TutorialSlice) -> void:
	sl.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

func _test_met_before_eligible() -> void:
	var before := _requires_closure("research_smithing")
	assert_true(before.has("craft_planks"), "research_smithing waits for craft_planks")
	var sl := _slice_with(before.filter(func(id: String) -> bool: return id != "craft_planks"))
	var facts := { "technologies": ["TechBasicSmithing"] }
	assert_eq(sl.complete_met(facts), [], "smithing researched early does not pass a step that is not yet eligible")
	assert_false(sl.is_done("research_smithing"), "so research_smithing is still open")
	assert_eq(sl.note_event("item_crafted", { "item": "ThornwoodPlank", "tags": [] }), "craft_planks", "the planks are made")
	var passed := sl.complete_met(facts)
	assert_true(passed.has("research_smithing"), "once eligible, the smithing already researched passes the step")
	assert_true(sl.is_done("research_smithing"), "and it is saved done")
	assert_true((State.load_state(FIXTURE)["done"] as Array).has("research_smithing"), "in the state file too")
	assert_true(str(sl.current_step().get("id", "")) != "research_smithing", "the card moves on")
	_drop(sl)

func _test_met_run() -> void:
	var before := _requires_closure("craft_forge")
	before.erase("research_smithing")
	var sl := _slice_with(before)
	var facts := { "technologies": ["TechBasicSmithing"], "items": { "Forge": 1 }, "tags": { "Forge": [] } }
	var passed := sl.complete_met(facts)
	assert_true(passed.has("research_smithing") and passed.has("craft_forge"), "smithing and the forge already made both pass")
	assert_true(passed.find("research_smithing") < passed.find("craft_forge"), "in the order they come up")
	assert_false(sl.is_done("place_forge"), "a forge not placed leaves place_forge open")
	var cur := str(sl.current_step().get("id", ""))
	assert_true(cur != "", "a step is on the card")
	assert_eq(sl.complete_met(facts), [], "nothing more is met")
	assert_eq(str(sl.current_step().get("id", "")), cur, "so the unmet step stays current")
	var fresh := _slice_with([])
	assert_eq(fresh.complete_met({}), [], "a new player with nothing meets nothing")
	assert_eq(str(fresh.current_step().get("id", "")), "move", "and stays on the first step")
	assert_eq(fresh.complete_met({ "technologies": ["TechBasicSmithing"] }), [], "an event-only first step is not passed by facts")
	fresh.free()
	sl.set_enabled(false)
	assert_eq(sl.complete_met(facts), [], "with the tutorial off nothing is passed")
	_drop(sl)

func _test_fact_kinds_audit() -> void:
	var fabric_kinds: Dictionary = GameData.TUTORIALS["Tutorial"].get("triggerKinds")
	for k in fabric_kinds:
		var fact := Rules.FACT_KINDS.has(str(k))
		var ev := Rules.EVENT_ONLY_KINDS.has(str(k))
		assert_true(fact or ev, "the trigger kind %s is a fact kind or event-only" % k)
		assert_false(fact and ev, "the trigger kind %s is not both" % k)
	for k in Rules.FACT_KINDS + Rules.EVENT_ONLY_KINDS:
		assert_true(fabric_kinds.has(str(k)), "the listed kind %s is a fabric trigger kind" % k)
	# Every fact kind's step can be met from some facts; an event-only step never is.
	var full := { "items": {}, "tags": {}, "stations": [], "bed": true, "shelter": true, "slots": [], "technologies": [],
		"waystones": true, "tier_up": true }
	for s in Rules.steps():
		var t: Dictionary = s["trigger"]
		if t.has("item"):
			full["items"][str(t["item"])] = 99
		if t.has("tag"):
			full["items"]["Tag_" + str(t["tag"])] = 99
			full["tags"]["Tag_" + str(t["tag"])] = [str(t["tag"])]
		if t.has("type"):
			full["stations"].append(str(t["type"]))
		if t.has("slot"):
			full["slots"].append(str(t["slot"]))
		if t.has("technology"):
			full["technologies"].append(str(t["technology"]))
	for s in Rules.steps():
		var kind := str(s["trigger"]["kind"])
		if Rules.FACT_KINDS.has(kind):
			assert_true(Rules.facts_complete(s, full), "the fact step %s can be met by facts" % s["id"])
		else:
			assert_false(Rules.facts_complete(s, full), "the event-only step %s is never met by facts" % s["id"])

func _test_peer_research() -> void:
	const TECH := "TechBasicCarpentry"
	var root: Node = (load("res://src/core/game_root.gd") as GDScript).new()   # never in the tree
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p5")
	reg._peer_ids[5] = "p5"
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var wire := MemoryTransport.new([5, 6])
	n.set_transport(wire)
	root._registry = reg
	root._networking = n
	var w := TutorialWiring.new()
	w.root = root
	for who in ["p5", "p6", "host", "player"]:
		w._on_tech_unlocked(TECH, who)
	assert_eq(wire.outbox.size(), 1, "one notice, for the peer's own research only")
	assert_eq(int(wire.outbox[0]["peer_id"]), 5, "to that peer")
	var packet: Dictionary = wire.outbox[0]["payload"]
	# The client's side: the packet is a tutorial event; an unknown technology is none.
	n._role = NetworkingSlice.Role.CLIENT
	var got: Array = []
	var on_event := func(kind: String, params: Dictionary) -> void: got.append([kind, params])
	GameBus.tutorial_event.connect(on_event)
	n._route_h2c(packet)
	n._route_h2c({ "type": "technology_researched", "technology": "no_such_technology" })
	GameBus.tutorial_event.disconnect(on_event)
	assert_eq(got, [["technology_researched", { "technology": TECH }]], "the client's tutorial hears of it")
	# Research that ended before its step came up is read from the client's own technology table.
	var tech := TechnologySlice.new()
	add_child(tech)
	var inv := InventorySlice.new()
	add_child(inv)
	var stations := StationSlice.new()
	add_child(stations)
	root._technology = tech
	root._inventory = inv
	root._station = stations
	root._is_client = true
	reg.local_player_id = ""
	w.slice = TutorialSlice.new()
	w.slice.path = FIXTURE
	add_child(w.slice)
	var before: Array = []
	for s: Dictionary in w.slice.steps():
		if str(s["id"]) == "research_carpentry":
			break
		before.append(str(s["id"]))
	w.slice.mark_done_silently(before)
	tech.apply_statuses({ TECH: "unlocked" })
	root._snapshot_pending = true
	w._facts_dirty = true
	w.pass_met_steps()
	assert_false(w.slice.is_done("research_carpentry"), "nothing is judged before the join snapshot")
	root._snapshot_pending = false
	w.pass_met_steps()
	assert_true(w.slice.is_done("research_carpentry"), "then the step the client already meets passes")
	for node: Node in [w.slice, tech, inv, stations, n, reg, root]:
		node.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))

func _test_facts_of() -> void:
	var rec := {
		"technology": { "TechBasicSmithing": "researched", "TechBasicCarpentry": "locked" },
		"equipment": { "MainHand": "StoneKnife", "Head": "" },
		"waystones": ["w1"],
		"skills": { "Woodcutting": "apprentice" },
	}
	var stations := [{ "type": "forge", "position": Vector3(10, 0, 0) }, { "type": "hearth", "position": Vector3(900, 0, 0) }]
	var f := TutorialWiring.facts_of(rec, { "Thornwood": 4 }, stations, Vector3.ZERO, false)
	assert_eq(f["technologies"], ["TechBasicSmithing"], "only a researched technology counts")
	assert_eq(f["slots"], ["MainHand"], "only a worn slot counts")
	assert_eq(f["stations"], ["forge"], "only a station near the player counts")
	assert_true(bool(f["waystones"]) and bool(f["tier_up"]), "a known waystone and a tier above novice count")
	assert_false(bool(f["bed"]) or bool(f["shelter"]), "no bed, no shelter")
	assert_true((f["tags"]["Thornwood"] as Array).has("material"), "the pack's items carry their tags")
	assert_true(Rules.facts_complete(_step("chop"), f), "four Thornwood held meet chop")
	assert_true(Rules.facts_complete(_step("research_smithing"), f), "the researched record meets research_smithing")
	assert_false(Rules.facts_complete(_step("research_carpentry"), f), "a locked technology does not meet its step")
	assert_true(Rules.facts_complete(_step("waystone"), f), "a known waystone meets waystone")
	assert_true(Rules.facts_complete(_step("tier_up"), f), "an apprentice tier meets tier_up")
	assert_true(Rules.facts_complete(_step("equip_weapon"), f), "a worn main hand meets equip_weapon")
	assert_true(Rules.facts_complete(_step("place_forge"), f), "the forge near the player meets place_forge")
	assert_false(Rules.facts_complete(_step("found_village"), f), "a far hearth does not meet found_village")
	assert_false(Rules.facts_complete(_step("build_shelter"), f), "no shelter, no build_shelter")
	var housed := TutorialWiring.facts_of({}, {}, [], Vector3.ZERO, true)
	assert_true(Rules.facts_complete(_step("build_shelter"), housed), "a sheltered bed meets build_shelter")
	var novice := TutorialWiring.facts_of({ "skills": { "Woodcutting": "novice" } }, {}, [], Vector3.ZERO, false)
	assert_false(bool(novice["tier_up"]), "a novice tier is no tier-up")
	assert_false(Rules.facts_complete(_step("chop"), novice), "an empty pack meets no gather step")
