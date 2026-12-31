extends "res://src/tests/test_support.gd"
## Phase 270 — the technology tree: a pure layout from the fabric's `requires` (columns by longest
## prerequisite chain, barycentre rows), a node per technology with its state, one line per edge, a
## zoom canvas that clamps and zooms around the cursor, and no entity id on a node or the detail panel.

const I18n := preload("res://src/core/i18n.gd")
const TechTreeLayout := preload("res://src/ui/tech_tree_layout.gd")
const TechTreeView := preload("res://src/ui/tech_tree_view.gd")
const ZoomCanvas := preload("res://src/ui/zoom_canvas.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const PeerWiring := preload("res://src/networking/peer_wiring.gd")
const SnapshotWiring := preload("res://src/persistence/snapshot_wiring.gd")
const CraftingWiring := preload("res://src/crafting/crafting_wiring.gd")
const ContentLocaleTests := preload("res://src/tests/suites/content_locale_tests.gd")

const NEW_KEYS := ["ui.tech_state_researched", "ui.tech_state_researching", "ui.tech_state_available",
	"ui.tech_state_locked", "ui.tech_fit", "ui.tech_select_hint", "ui.tech_cost", "ui.tech_time", "ui.tech_time_left",
	"ui.tech_requires", "ui.tech_unlocks"]

func register() -> void:
	_run_test("tech tree: every technology's column is greater than each prerequisite's", _test_columns)
	_run_test("tech tree: the layout is identical across runs and input orders", _test_deterministic)
	_run_test("tech tree: barycentre passes reduce crossings", _test_barycentre)
	_run_test("tech tree: each requires edge is drawn exactly once, lit when researched", _test_edges_once)
	_run_test("tech tree: zoom stays within its clamp and zooms around the cursor", _test_zoom)
	_run_test("tech tree: fit and centre on the newest available technology", _test_fit_and_centre)
	_run_test("tech tree (362): the research under way fills a bar and tells its time left", _test_research_bar)
	_run_test("tech tree (362): a reconnect or a reload resumes the research clock", _test_research_clock_resumes)
	_run_test("tech tree (362): every path that sends a player its tree sends seconds left, no host time", _test_research_wire_paths)
	_run_test("tech tree (362): the tree sent at the start of a research already carries its end", _test_research_start_snapshot)
	_run_test("tech tree (362): a join snapshot's research applies on arrival, not after the bake wait", _test_research_snapshot_on_arrival)
	_run_test("tech tree (#976): the state line ends above the progress bar", _test_progress_bar_clears_label)
	_run_test("tech tree (#976): a record whose technology is no table is sent as an empty one", _test_wire_statuses_any_record)
	_run_test("tech tree: a node's state follows the player's research", _test_state_follows_research)
	_run_test("tech tree: the detail panel shows cost, time, unlocks and a Research button when available", _test_detail_panel)
	_run_test("tech tree: the books list is gone from the technology window (358) and the tree row has the room", _test_writing_list_height)
	_run_test("tech tree: selecting nodes does not grow the window", _test_detail_rows_detached)
	_run_test("tech tree: a drag whose release was missed does not pan", _test_drag_needs_button)
	_run_test("tech tree: no node or panel shows an entity id", _test_no_entity_ids)
	_run_test("tech tree: every new string is in both locales", _test_locales)
	_run_test("tech tree: a refused research shows its notice beside the Research button in the error colour (359)", _test_refusal_beside_button)
	_run_test("tech tree: no Requires line for a technology that requires nothing (359)", _test_requires_line)

func _test_columns() -> void:
	var lay := TechTreeLayout.for_fabric()
	var reqs := TechTreeLayout.fabric_requires()
	assert_eq((lay["column"] as Dictionary).size(), GameData.TECHNOLOGIES.size(), "every technology has a column")
	var deep := 0
	for id: String in reqs:
		for r in reqs[id]:
			assert_true(int(lay["column"][id]) > int(lay["column"][str(r)]), "%s sits right of its prerequisite %s" % [id, r])
		deep = maxi(deep, int(lay["column"][id]))
	assert_true(deep >= 2, "the fabric tree has a chain of at least three (%d)" % deep)
	# A longest chain decides the column, not the nearest prerequisite.
	var syn := TechTreeLayout.layout({"A": [], "B": ["A"], "C": ["B"], "D": ["A", "C"]})
	assert_eq(syn["column"], {"A": 0, "B": 1, "C": 2, "D": 3}, "D's column is its longest chain A-B-C-D")
	for id in syn["row"]:
		assert_eq(int(syn["row"][id]), 0, "%s is alone in its column" % id)

func _test_deterministic() -> void:
	var a := TechTreeLayout.layout(TechTreeLayout.fabric_requires())
	var b := TechTreeLayout.layout(TechTreeLayout.fabric_requires())
	assert_eq(a, b, "two runs on the fabric give the same layout")
	assert_eq(TechTreeLayout.for_fabric(), a, "the cached layout is that layout")
	var forward := {"T1": [], "T2": [], "T3": ["T1"], "T4": ["T2", "T1"], "T5": ["T3", "T4"], "T6": ["T2"]}
	var backward := {}
	var keys: Array = forward.keys()
	keys.reverse()
	for k in keys:
		var r: Array = (forward[k] as Array).duplicate()
		r.reverse()
		backward[k] = r
	assert_eq(TechTreeLayout.layout(forward), TechTreeLayout.layout(backward), "key and prerequisite order do not change the layout")

func _test_barycentre() -> void:
	# In id order A, B over C, D the lines A->D and B->C cross; the barycentre pass uncrosses them.
	var req := {"A": [], "B": [], "C": ["B"], "D": ["A"]}
	var id_order := [["A", "B"], ["C", "D"]]
	var edges := [["A", "D"], ["B", "C"]]
	assert_eq(TechTreeLayout.crossings(id_order, edges), 1, "id order crosses once")
	var lay := TechTreeLayout.layout(req)
	assert_eq(int(lay["crossings"]), 0, "the layout has no crossing")
	assert_eq(TechTreeLayout.crossings(lay["columns"], lay["edges"]), 0, "and its columns agree")
	# On the fabric, the layout never has more crossings than plain id order.
	var fab := TechTreeLayout.for_fabric()
	var plain: Array = []
	for c in (fab["columns"] as Array).size():
		var col: Array = (fab["columns"][c] as Array).duplicate()
		col.sort()
		plain.append(col)
	assert_true(int(fab["crossings"]) <= TechTreeLayout.crossings(plain, fab["edges"]), "the fabric layout crosses no more than id order")

func _new_tree_ui() -> Array:
	var ui := _new_test_ui()
	var inv := InventorySlice.new()
	add_child(inv)
	var craft := CraftingSlice.new()
	add_child(craft)
	var tech := TechnologySlice.new()
	add_child(tech)
	ui.inventory_slice = inv
	ui.crafting_slice = craft
	ui.technology_slice = tech
	tech.inventory_slice = inv
	ui.refresh_technology()
	return [ui, inv, craft, tech]

func _free_all(nodes: Array) -> void:
	for n: Node in nodes:
		n.free()

func _test_edges_once() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	assert_true(tree != null, "the Technology window has a tree")
	assert_eq((tree.nodes as Dictionary).size(), GameData.TECHNOLOGIES.size(), "one node per technology")
	var reqs := TechTreeLayout.fabric_requires()
	var expected := 0
	var seen: Dictionary = {}
	for s: Dictionary in tree.segments:
		var key := "%s>%s" % [s["from"], s["to"]]
		seen[key] = int(seen.get(key, 0)) + 1
	for id: String in reqs:
		for r in reqs[id]:
			expected += 1
			assert_eq(int(seen.get("%s>%s" % [r, id], 0)), 1, "%s -> %s is drawn once" % [r, id])
	assert_eq((tree.segments as Array).size(), expected, "no other line is drawn")
	for s: Dictionary in tree.segments:
		assert_false(bool(s["lit"]), "nothing researched: no line is lit")
		assert_true((s["a"] as Vector2).x < (s["b"] as Vector2).x, "a line runs left to right")
	tech.apply_statuses({"TechBasicSmithing": "unlocked"})
	ui.refresh_technology()
	for s: Dictionary in tree.segments:
		assert_eq(bool(s["lit"]), s["from"] == "TechBasicSmithing", "%s -> %s lit only from a researched prerequisite" % [s["from"], s["to"]])
	assert_eq((tree.segments as Array).size(), expected, "a refresh does not add lines")
	assert_eq((tree.nodes as Dictionary).size(), GameData.TECHNOLOGIES.size(), "or nodes")
	_free_all(parts)

func _test_zoom() -> void:
	var c = ZoomCanvas.new()
	c.size = Vector2(400, 300)
	var pivot := Vector2(120, 80)
	var under: Vector2 = c.to_content(pivot)
	c.zoom_at(1.5, pivot)
	assert_true(is_equal_approx(c.zoom, 1.5), "the zoom changed")
	assert_true((c.to_content(pivot) as Vector2).is_equal_approx(under), "the point under the cursor stays put")
	for i in 40:
		c.zoom_at(2.0, pivot)
	assert_eq(c.zoom, c.max_zoom, "zooming in stops at the clamp")
	assert_true((c.to_content(pivot) as Vector2).is_equal_approx(under), "still around the cursor at the clamp")
	for i in 40:
		c.zoom_at(0.5, Vector2(300, 200))
	assert_eq(c.zoom, c.min_zoom, "zooming out stops at the clamp")
	# A wheel notch zooms around the mouse position.
	var before: float = c.zoom
	var at := Vector2(200, 150)
	var spot: Vector2 = c.to_content(at)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = at
	c._gui_input(wheel)
	assert_true(c.zoom > before, "the wheel zooms in")
	assert_true((c.to_content(at) as Vector2).is_equal_approx(spot), "around the cursor")
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 1000.0
	pinch.position = at
	c._gui_input(pinch)
	assert_eq(c.zoom, c.max_zoom, "a pinch is clamped too")
	# Dragging pans.
	var off: Vector2 = c.offset
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	c._gui_input(press)
	var move := InputEventMouseMotion.new()
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	move.relative = Vector2(30, -10)
	c._gui_input(move)
	assert_eq(c.offset, off + Vector2(30, -10), "a drag pans")
	assert_eq((c.content as Control).position, c.offset, "the content follows the offset")
	assert_eq((c.content as Control).scale, Vector2(c.zoom, c.zoom), "and the zoom")
	assert_eq(ZoomCanvas.zoom_about(Vector2(10, 10), 1.0, 2.0, Vector2(10, 10)), Vector2(10, 10), "zooming about the origin keeps it")
	c.free()

func _test_fit_and_centre() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tree = ui._tech_tree
	tree.size = Vector2(500, 320)
	tree.fit_all()
	var r: Rect2 = tree.bounds()
	var tl: Vector2 = tree.to_canvas(r.position)
	var br: Vector2 = tree.to_canvas(r.end)
	assert_true(tl.x >= -0.5 and tl.y >= -0.5 and br.x <= 500.5 and br.y <= 320.5, "fit shows the whole tree")
	assert_true(tree.zoom >= tree.min_zoom and tree.zoom <= tree.max_zoom, "inside the clamp")
	# Nothing researched: the newest available technology is the deepest root-level one.
	var newest: String = TechTreeView.newest_available(tree.layout, tree.states)
	assert_true(newest != "", "something is available at the start")
	assert_eq(tree.state_of(newest), TechTreeView.STATE_AVAILABLE, "it is available")
	var tech = parts[3]
	tech.apply_statuses({"TechBasicSmithing": "unlocked"})
	ui.refresh_technology()
	newest = TechTreeView.newest_available(tree.layout, tree.states)
	assert_true(int(tree.layout["column"][newest]) >= 1, "researching a root makes a deeper technology the newest (%s)" % newest)
	tree.center_on_newest()
	assert_true((tree.to_canvas(tree.node_center(newest)) as Vector2).is_equal_approx(Vector2(250, 160)), "the view centres on it")
	_free_all(parts)

## Phase 362 — a two-minute research, so a slow runner's stall stays inside the clock assertions' margins.
const LONG_TECH := "TechVoidMastery"

## Keeps what the host would send a peer about its own record.
class OwnStateCatcher extends NetworkingSlice:
	var sent: Array = []
	func send_own_state(_peer_id: int, data: Dictionary) -> void:
		sent.append(data)

## Phase 362 — a research started at t0 for d seconds reads (now - t0) / d, clamped, on the node and in the detail
## panel; hidden when none runs; the same after the window is reopened.
func _test_research_bar() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	var id := LONG_TECH
	var d := float(tech.get_tech_data(id)["researchDuration"])
	ui.open_window(ui.WINDOW_TECHNOLOGY)
	tree.select(id)
	var node_bar := (tree.nodes[id] as Button).get_node("Progress") as ProgressBar
	assert_eq(tech.research_progress(id), -1.0, "no progress with no research")
	assert_true(ui._tech_detail.get_node_or_null("ResearchProgress") == null, "no bar in the details")
	assert_false(node_bar.visible, "nor on the node")
	tech.apply_statuses({ id: "researching" })
	ui.refresh_technology()
	var bar := ui._tech_detail.get_node_or_null("ResearchProgress") as ProgressBar
	assert_true(bar != null and node_bar.visible, "both bars show while it runs")
	assert_true(absf(bar.value) < 0.05, "empty at the start (%.3f)" % bar.value)
	# The clock moves; the open window follows it in place.
	tech._deadlines_for("")[id] = Time.get_unix_time_from_system() + d * 0.25
	ui._process(0.016)
	assert_true(is_instance_valid(bar) and bar.get_parent() == ui._tech_detail, "the details are not rebuilt")
	assert_true(absf(bar.value - 0.75) < 0.05, "(now - t0) / d in the details (%.3f)" % bar.value)
	assert_true(absf(node_bar.value - 0.75) < 0.05, "and on the node (%.3f)" % node_bar.value)
	assert_eq((ui._tech_detail.get_node("ResearchLeft") as Label).text,
		I18n.t("ui.tech_time_left", [I18n.number(ceili(d * 0.25))]), "the time left, in the locale's numbers")
	ui.close_window(ui.WINDOW_TECHNOLOGY)
	ui.open_window(ui.WINDOW_TECHNOLOGY)
	bar = ui._tech_detail.get_node_or_null("ResearchProgress") as ProgressBar
	assert_true(bar != null and absf(bar.value - 0.75) < 0.05, "reopening the window shows the same value")
	tech._deadlines_for("")[id] = Time.get_unix_time_from_system() - 5.0
	ui._process(0.016)
	assert_eq(bar.value, 1.0, "past its end the bar is full")
	tech._tick_research()
	ui.refresh_technology()
	assert_eq(tree.state_of(id), TechTreeView.STATE_RESEARCHED, "the node shows as learned")
	assert_true(ui._tech_detail.get_node_or_null("ResearchProgress") == null and not node_bar.visible, "and the bars are gone")
	ui.close_window(ui.WINDOW_TECHNOLOGY)
	_free_all(parts)

## Phase 362 — the record keeps when a research ends and the wire says how long is left, so neither a reconnect to a
## running host nor a reload restarts it; a value out of range never makes it longer than the fabric's duration.
func _test_research_clock_resumes() -> void:
	var id := LONG_TECH
	var host := TechnologySlice.new()
	var client := TechnologySlice.new()
	add_child(host)
	add_child(client)
	client.is_authoritative = false
	var d := float(host.get_tech_data(id)["researchDuration"])
	host.apply_statuses({ id: "researching" }, "p1")
	# A record written at the start and read when three quarters are done.
	var end := Time.get_unix_time_from_system() + d * 0.25
	host._deadlines_for("p1")[id] = end
	var record: Dictionary = JSON.parse_string(JSON.stringify(host.get_statuses("p1")))
	host.apply_statuses(record, "p1")
	assert_true(absf(float(host._deadlines_for("p1")[id]) - end) < 0.01, "a reconnect keeps the end time")
	var wire := TechnologySlice.wire_statuses(record)
	assert_false(wire.has(TechnologySlice.ENDS_KEY), "no host clock on the wire")
	assert_true(record.has(TechnologySlice.ENDS_KEY), "and the record is left as it was")
	client.apply_statuses(wire)
	assert_true(absf(client.research_progress(id) - 0.75) < 0.05, "the client reads the host's progress (%.3f)" % client.research_progress(id))
	record[TechnologySlice.ENDS_KEY] = { id: Time.get_unix_time_from_system() - 60.0 }
	host.apply_statuses(record, "p1")
	host._tick_research()
	assert_true(host.is_unlocked(id, "p1"), "a research that ended while the host was down is learned")
	for odd: Variant in [{ id: 1.0e18 }, { id: "soon" }, { id: INF }, { id: NAN }, [], null]:
		for key: String in [TechnologySlice.ENDS_KEY, TechnologySlice.LEFT_KEY]:
			client.apply_statuses({ id: "researching", key: odd })
			var left: float = client.research_seconds_left(id)
			assert_true(left > d - 1.0 and left <= d, "%s = %s: a whole duration, no more (%.1f)" % [key, odd, left])
	client.apply_statuses({ id: "researching", TechnologySlice.LEFT_KEY: { id: -5.0 } })
	assert_eq(client.research_seconds_left(id), 0.0, "a negative time left is due")
	host.free()
	client.free()

func _test_research_wire_paths() -> void:
	var id := LONG_TECH
	var root := GameRoot.new()
	var registry := PlayerRegistry.new()
	root._registry = registry
	registry.record_technology("p1", { id: "researching", TechnologySlice.ENDS_KEY: { id: Time.get_unix_time_from_system() + 40.0 } })
	var peer := PeerWiring.new()
	peer.root = root
	var snap := SnapshotWiring.new()
	snap.root = root
	for sent: Dictionary in [peer._own_state_payload("p1")["technology"], snap.snapshot_own_record("p1")["technology"]]:
		assert_false(sent.has(TechnologySlice.ENDS_KEY), "the host's end time is not sent")
		assert_true(absf(float(sent.get(TechnologySlice.LEFT_KEY, {}).get(id, -1.0)) - 40.0) < 5.0, "the seconds left are")
	# The third path: a points grant or a discovery sends the tree alone.
	var net := OwnStateCatcher.new()
	var tech := TechnologySlice.new()
	root._networking = net
	root._technology = tech
	tech._status_for("p1")[id] = "researching"
	tech._deadlines_for("p1")[id] = Time.get_unix_time_from_system() + 40.0
	registry._peer_ids[7] = "p1"
	var crafting := CraftingWiring.new()
	crafting.root = root
	crafting._on_research_points_synced("p1", 1)
	assert_eq(net.sent.size(), 1, "the points sync reached the owner's peer")
	if net.sent.size() == 1:
		var tree: Dictionary = net.sent[0]["technology"]
		assert_false(tree.has(TechnologySlice.ENDS_KEY), "with no host time")
		assert_true(absf(float(tree.get(TechnologySlice.LEFT_KEY, {}).get(id, -1.0)) - 40.0) < 5.0, "and the seconds left")
	tech.free()
	net.free()
	registry.free()
	root.free()

func _test_research_start_snapshot() -> void:
	var tech := TechnologySlice.new()
	add_child(tech)
	var seen: Array = []
	var on_points := func(_pid: String, _points: int) -> void: seen.append(tech.get_statuses("p1"))
	GameBus.research_points_synced.connect(on_points)
	tech._start_research(LONG_TECH, tech.get_tech_data(LONG_TECH), "locked", "p1", 0)
	GameBus.research_points_synced.disconnect(on_points)
	assert_true(seen.size() > 0 and (seen[0] as Dictionary).get(TechnologySlice.ENDS_KEY, {}).has(LONG_TECH),
		"the first points sync carries the end time")
	tech.free()

## The held join snapshot must not keep the research state: a completion pushed during the bake wait would be undone.
## A client whose bake always has to be fetched.
class HeldSnapshot extends SnapshotWiring:
	func _hold_for_bake_fetch(data: Dictionary) -> bool:
		_held_snapshot = data
		return true

func _test_progress_bar_clears_label() -> void:
	var parts := _new_tree_ui()
	var node: Button = parts[0]._tech_tree.nodes[LONG_TECH]
	var state: Label = node.get_node("State")
	var bar: ProgressBar = node.get_node("Progress")
	var size := state.get_theme_font_size("font_size")
	var text_bottom: float = state.position.y + state.get_theme_font("font").get_height(size)
	assert_true(text_bottom <= bar.position.y, "the state line's descenders end above the bar (%.0f, bar at %.0f)" % [text_bottom, bar.position.y])
	assert_true(bar.position.y + maxf(bar.size.y, bar.custom_minimum_size.y) <= TechTreeView.NODE_SIZE.y, "which stays inside the node")
	_free_all(parts)

func _test_wire_statuses_any_record() -> void:
	for bad: Variant in ["unlocked", 7, [1], null]:
		assert_eq(TechnologySlice.wire_statuses(bad), {}, "a record holding %s is sent as an empty table" % [bad])
	assert_eq(TechnologySlice.wire_statuses({ LONG_TECH: "unlocked" }), { LONG_TECH: "unlocked" }, "a table goes as it is")

func _test_research_snapshot_on_arrival() -> void:
	var root := GameRoot.new()
	var registry := PlayerRegistry.new()
	var tech := TechnologySlice.new()
	tech.is_authoritative = false
	root._registry = registry
	root._technology = tech
	var snap := HeldSnapshot.new()
	snap.root = root
	root._is_client = true
	var circumference := TerrainSlice.circumference_km()
	var data := { "seed": 5, "circumferenceKm": circumference, "technology": { LONG_TECH: "researching", TechnologySlice.LEFT_KEY: { LONG_TECH: 30.0 } },
		"inventory": { "wolf_fang": 1 }, "inventory_durability": {}, "bed": { "old": 1 }, "companions": ["wolf_1"], "player": { "hp": 90.0 } }
	snap.on_world_snapshot_received(data)
	var held: Dictionary = snap._held_snapshot
	assert_true(held.has("seed") and not held.has("technology"), "what is held no longer carries the tree")
	assert_true(data.has("technology"), "the packet is left as it was")
	assert_true(absf(tech.research_seconds_left(LONG_TECH) - 30.0) < 5.0, "the clock runs from arrival")
	# The host's newer own-state pushes reach the held snapshot, so applying it later puts nothing back.
	snap.note_own_state({ "bed": {}, "companions": [], "clan_view": {} })
	snap._on_inventory_synced("", { "wolf_fang": 3 }, { "wolf_fang": [5] })
	snap._on_inventory_synced("somebody", { "wolf_fang": 9 }, {})
	snap._hp_before_hit = 90.0
	snap._on_player_damaged(25.0, "boar", "player")
	assert_eq([held["bed"], held["companions"], held["inventory"], held["inventory_durability"]], [{}, [], { "wolf_fang": 3 }, { "wolf_fang": [5] }], "each key it carries is the newest")
	assert_eq(held["player"]["hp"], 65.0, "the health is the one after the hit")
	assert_false(held.has("clan_view"), "it gains no key it did not carry")
	assert_eq([data["bed"], data["player"]["hp"]], [{ "old": 1 }, 90.0], "and the packet still is as it was")
	TerrainSlice.adopt_record_circumference({ "circumferenceKm": circumference })
	tech.free()
	registry.free()
	root.free()

func _test_state_follows_research() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	assert_eq(tree.state_of("TechBasicSmithing"), TechTreeView.STATE_AVAILABLE, "a root is available")
	assert_eq(tree.state_of("TechMasterForge"), TechTreeView.STATE_LOCKED, "its dependent is locked")
	tech.apply_statuses({"TechBasicSmithing": "researching"})
	ui.refresh_technology()
	assert_eq(tree.state_of("TechBasicSmithing"), TechTreeView.STATE_RESEARCHING, "research begun")
	assert_eq(tree.state_of("TechMasterForge"), TechTreeView.STATE_LOCKED, "still locked")
	tech.apply_statuses({"TechBasicSmithing": "unlocked"})
	ui.refresh_technology()
	assert_eq(tree.state_of("TechBasicSmithing"), TechTreeView.STATE_RESEARCHED, "researched")
	assert_eq(tree.state_of("TechMasterForge"), TechTreeView.STATE_AVAILABLE, "its dependent is now available")
	var label: Label = (tree.nodes["TechMasterForge"] as Button).get_node("State")
	assert_eq(label.text, I18n.t("ui.tech_state_available"), "the node says so")
	for row: Dictionary in ui.technology_rows():
		assert_eq(tree.state_of(str(row["id"])), str(row["state"]), "%s: the node shows the row's state" % row["id"])
	_free_all(parts)

func _texts(root: Node) -> Array:
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.is_queued_for_deletion():
			continue
		if n is Label:
			out.append((n as Label).text)
		elif n is Button:
			out.append((n as Button).text)
		if n is Control and (n as Control).tooltip_text != "":
			out.append((n as Control).tooltip_text)
		stack.append_array(n.get_children())
	return out

func _test_detail_panel() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	assert_eq(_texts(ui._tech_detail), [I18n.t("ui.tech_select_hint")], "nothing selected: a hint")
	tech.grant_points("", "craft", tech.research_cost("TechBasicSmithing"))
	ui.refresh_technology()
	(tree.nodes["TechBasicSmithing"] as Button).pressed.emit()
	assert_eq(tree.selected, "TechBasicSmithing", "clicking a node selects it")
	var texts := _texts(ui._tech_detail)
	var data: Dictionary = tech.get_tech_data("TechBasicSmithing")
	assert_true(texts.has(I18n.content("tech", "TechBasicSmithing")), "the panel names it")
	assert_true(texts.has(I18n.content("tech", "TechBasicSmithing", "desc")), "with its description")
	assert_true(texts.has(I18n.t("ui.tech_time", [I18n.number(int(data.get("researchDuration", 0)))])), "its time")
	var cost_line := false
	for t: String in texts:
		if t.begins_with(I18n.t("ui.tech_cost", ["§", ""]).get_slice("§", 0)) and t.contains(I18n.number(tech.research_cost("TechBasicSmithing"))):
			cost_line = true
	assert_true(cost_line, "its cost in research points")
	for rid in data.get("unlocks", []):
		assert_true(texts.has(I18n.content("recipe", str(rid))), "the unlocked recipe %s is shown (icon tooltip or name)" % rid)
	var btn: Button = ui._tech_detail.find_child("Research", true, false)
	assert_true(btn != null and not btn.disabled, "an available technology has a Research button")
	var asked: Array = []
	var on_req := func(id: String) -> void: asked.append(id)
	GameBus.research_requested.connect(on_req)
	btn.pressed.emit()
	GameBus.research_requested.disconnect(on_req)
	assert_eq(asked, ["TechBasicSmithing"], "it sends the research request (the host checks it)")
	tree.select("TechMasterForge")
	assert_true(ui._tech_detail.find_child("Research", true, false) == null, "a locked technology has no Research button")
	_free_all(parts)

## Lays the Technology content out at its minimum size (no frames run in the suite) and returns the tree row's height.
func _tree_row_height(ui) -> float:
	var row: Container = ui._tech_tree.get_parent()
	var content: Container = row.get_parent()
	content.size = content.get_combined_minimum_size()
	content.notification(Container.NOTIFICATION_SORT_CHILDREN)
	row.notification(Container.NOTIFICATION_SORT_CHILDREN)
	return row.size.y

func _test_writing_list_height() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var row: Control = ui._tech_tree.get_parent()
	var content: Control = row.get_parent()
	assert_true(content.find_child("TechWritingScroll", true, false) == null, "Phase 358: the books list is gone, the tree has the room")
	assert_true((row.size_flags_vertical & Control.SIZE_EXPAND) != 0, "the tree row expands vertically")
	assert_true(_tree_row_height(ui) > 0.0, "the tree row has a height (%.0f)" % _tree_row_height(ui))
	var before: float = content.get_combined_minimum_size().y
	tech.grant_points("", "craft", tech.research_cost("TechBasicSmithing"))
	ui.refresh_technology()
	for id: String in ui._tech_tree.nodes:
		ui._tech_tree.select(id)
	assert_eq(content.get_combined_minimum_size().y, before, "the details scroll: selecting never raises the content's minimum height")
	var detail_scroll: Control = ui._tech_detail.get_parent()
	assert_true(detail_scroll is ScrollContainer, "the details sit in their own scroll area")
	assert_eq(ui._tech_tree.get_parent(), detail_scroll.get_parent(), "beside the tree")
	_free_all(parts)

func _test_detail_rows_detached() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tree = ui._tech_tree
	for id: String in tree.nodes:
		tree.select(id)
		for n: Node in ui._tech_detail.get_children():
			assert_false(n.is_queued_for_deletion(), "%s: no old detail row is left in the panel" % id)
	_free_all(parts)

func _test_drag_needs_button() -> void:
	var canvas: Control = ZoomCanvas.new()
	canvas.size = Vector2(400, 300)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	canvas._gui_input(press)
	var held := InputEventMouseMotion.new()
	held.button_mask = MOUSE_BUTTON_MASK_LEFT
	held.relative = Vector2(10, 5)
	var start: Vector2 = canvas.offset
	canvas._gui_input(held)
	assert_true(canvas.offset != start, "a held button pans")
	# The release is lost (window closed mid-drag): plain motion must not pan.
	var loose := InputEventMouseMotion.new()
	loose.relative = Vector2(30, 30)
	var after: Vector2 = canvas.offset
	canvas._gui_input(loose)
	assert_eq(canvas.offset, after, "motion with no button held does not pan")
	canvas._gui_input(held)
	assert_eq(canvas.offset, after, "and the stuck drag is dropped")
	canvas.free()

func _test_no_entity_ids() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	tech.apply_statuses({"TechBasicSmithing": "unlocked", "TechAlchemy": "researching"})
	var ids := ContentLocaleTests.entity_ids()
	for loc: String in ["en", "pt_BR"]:
		var before := TranslationServer.get_locale()
		TranslationServer.set_locale(loc)
		var raw := {}
		for kind: String in ids:
			for id in ids[kind]:
				if I18n.content(kind, str(id)) != str(id):
					raw[str(id)] = kind
		ui.refresh_technology()
		var texts := _texts(tree)
		for id: String in tree.nodes:
			tree.select(id)
			texts.append_array(_texts(ui._tech_detail))
		assert_true(texts.size() > GameData.TECHNOLOGIES.size() * 3, "%s: the audit read the nodes and panels (%d)" % [loc, texts.size()])
		for text: String in texts:
			assert_false(text.contains("⟨"), "%s: no missing-name marker in '%s'" % [loc, text])
			assert_false(raw.has(text.strip_edges()), "%s: a label is the id '%s'" % [loc, text])
			for word in text.split(" ", false):
				var token := word.strip_edges().trim_suffix(",").trim_suffix(":").trim_suffix(".")
				# A skill category id (Phase 274: "crafting", "combat") is a plain English word, so prose may use it;
				# only a whole label that is the category id betrays one.
				assert_false(raw.has(token) and raw[token] != "category", "%s: '%s' shows the %s id %s" % [loc, text, raw.get(token, ""), token])
		TranslationServer.set_locale(before)
	_free_all(parts)

func _test_locales() -> void:
	var cats: Dictionary = I18n.parse_csv(I18n.CATALOG_PATH)["catalog"]
	for loc: String in ["en", "pt_BR"]:
		for key: String in NEW_KEYS:
			assert_true((cats[loc] as Dictionary).has(key) and str(cats[loc][key]) != "", "%s has %s" % [loc, key])
	for key: String in NEW_KEYS:
		assert_true(str(cats["en"][key]) != str(cats["pt_BR"][key]) or key == "ui.tech_time", "%s is translated" % key)

## Phase 359 — the refusal sits in a node beside the Research button, in `WindowStyle.ERROR`, not under the title;
## another selection clears it, and so does a research that starts.
func _test_refusal_beside_button() -> void:
	const WindowStyle := preload("res://src/ui/window_style.gd")
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	tree.select("TechBasicSmithing")
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "no notice before a refusal")
	ui._technology_feedback.text = "before"
	ui._on_research_resolved({ "tech_id": "TechBasicSmithing", "success": false, "reason": "missing_materials", "status": "", "player_id": "" })
	ui.refresh_technology()   # the window redraws when open (`_on_research_resolved`) or when it opens
	var btn: Button = ui._tech_detail.find_child("Research", true, false)
	var notice: Label = ui._tech_detail.find_child("ResearchNotice", true, false)
	assert_true(btn != null, "the Research button is still drawn")
	assert_true(notice != null, "a refused research puts a notice in the detail panel")
	if btn != null and notice != null:
		assert_eq(notice.get_parent(), btn.get_parent(), "the notice sits in the Research button's row")
		assert_true(notice.get_parent() is HBoxContainer, "beside it, not under it")
		assert_eq(notice.text, I18n.reason_text("missing_materials"), "it says why")
		assert_true(notice.has_theme_color_override("font_color"), "it is coloured")
		assert_eq(notice.get_theme_color("font_color"), WindowStyle.ERROR, "with the window error colour")
	assert_eq(ui._technology_feedback.text, "", "the line under the title does not carry the refusal")
	assert_true(WindowStyle.ERROR.r > WindowStyle.ERROR.g and WindowStyle.ERROR.b > WindowStyle.ERROR.g, "the error colour is pink")
	tree.select("TechBasicSmithing")
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) != null, "re-selecting the same technology keeps it")
	ui.close_window(ui.WINDOW_TECHNOLOGY)
	ui.refresh_technology()
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "closing the window clears it")
	ui._on_research_resolved({ "tech_id": "TechBasicSmithing", "success": false, "reason": "missing_materials", "status": "", "player_id": "someone-else" })
	ui.refresh_technology()
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "another player's refusal (listen host) is not shown")
	ui._on_research_resolved({ "tech_id": "TechMasterForge", "success": false, "reason": "missing_materials", "status": "", "player_id": "" })
	tree.select("TechMasterForge")
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "a refusal for a technology not on show is not kept")
	tree.select("TechBasicSmithing")
	ui._on_research_resolved({ "tech_id": "TechBasicSmithing", "success": false, "reason": "missing_materials", "status": "", "player_id": "" })
	ui.refresh_technology()
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) != null, "refused again")
	tree.select("TechMasterForge")
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "selecting another technology clears it")
	tree.select("TechBasicSmithing")
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "and it does not come back")
	ui._on_research_resolved({ "tech_id": "TechBasicSmithing", "success": false, "reason": "insufficient_points", "status": "", "player_id": "" })
	ui.refresh_technology()
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) != null, "a second refusal shows again")
	tech.grant_points("", "craft", tech.research_cost("TechBasicSmithing"))
	ui._on_research_resolved({ "tech_id": "TechBasicSmithing", "success": true, "reason": "", "status": "researching", "player_id": "" })
	ui.refresh_technology()
	assert_true(ui._tech_detail.find_child("ResearchNotice", true, false) == null, "a research that starts clears it")
	assert_eq(ui._technology_feedback.text, I18n.t("ui.researching", [I18n.content("tech", "TechBasicSmithing")]), "a started research is still announced under the title")
	_free_all(parts)

## Phase 359 — a technology with no prerequisites has no Requires node; one with prerequisites lists them as before.
func _test_requires_line() -> void:
	var parts := _new_tree_ui()
	var ui = parts[0]
	var tech = parts[3]
	var tree = ui._tech_tree
	var root := ""
	var child := ""
	for id: String in GameData.TECHNOLOGIES:
		var req: Array = tech.get_tech_data(id).get("requires", [])
		if req.is_empty() and root == "":
			root = id
		elif not req.is_empty() and child == "":
			child = id
	assert_true(root != "" and child != "", "the fabric has a root technology and one with prerequisites")
	tree.select(root)
	assert_true(ui._tech_detail.find_child("TechRequires", true, false) == null, "%s requires nothing: no Requires node" % root)
	var head := I18n.t("ui.tech_requires", ["§"]).get_slice("§", 0)
	for t: String in _texts(ui._tech_detail):
		assert_false(t.begins_with(head), "and no Requires text anywhere in the panel (%s)" % t)
	tree.select(child)
	var line: Label = ui._tech_detail.find_child("TechRequires", true, false)
	assert_true(line != null, "%s has prerequisites: a Requires line" % child)
	if line != null:
		var req: Array = tech.get_tech_data(child).get("requires", [])
		assert_eq(line.text, I18n.t("ui.tech_requires", [I18n.content_list("tech", req)]), "naming them as before")
	_free_all(parts)
