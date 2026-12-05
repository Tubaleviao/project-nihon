extends "res://src/tests/test_support.gd"
## Phase 271 — the skill wheel: a pure layout from the fabric's affinity and depth, a rim of professions, and every
## new string in both locales. Phase 313: one icon-only node per skill, a unique icon each, right click opens the page.

const I18n := preload("res://src/core/i18n.gd")
const SkillWheelLayout := preload("res://src/ui/skill_wheel_layout.gd")
const SkillWheelView := preload("res://src/ui/skill_wheel_view.gd")

const NEW_KEYS := ["ui.skills_fit", "ui.profession_locked", "ui.profession_active", "ui.profession_mastered"]

func register() -> void:
	_run_test("skill wheel: the layout is identical across runs", _test_deterministic)
	_run_test("skill wheel: a one-profession node lies on that profession's ray", _test_on_ray)
	_run_test("skill wheel: a deeper node of a skill lies farther from the centre", _test_deeper_farther)
	_run_test("skill wheel: nodes with no affinity lie inside the centre disc", _test_centre_disc)
	_run_test("skill wheel: a shared skill lies between its professions, nearer the centre than a deep one", _test_shared_between)
	_run_test("skill wheel: node states follow the player's tiers", _test_states)
	_run_test("skill wheel: no node label equals a tier name or an entity id", _test_labels)
	_run_test("skill wheel: the view builds one icon-only button per skill", _test_one_button_per_skill)
	_run_test("skill wheel: every skill has its own icon placeholder", _test_unique_icons)
	_run_test("skill wheel: no two skill icons overlap", _test_no_overlap)
	_run_test("skill wheel: a right drag pans by the mouse's distance at any zoom", _test_pan_zoomed)
	_run_test("skill wheel: a right click without a drag opens the page, a right drag pans and opens nothing", _test_right_click)
	_run_test("skill wheel: every new string is in both locales", _test_locales)

func _test_deterministic() -> void:
	var a := SkillWheelLayout.layout(SkillWheelLayout.fabric_professions(), SkillWheelLayout.fabric_nodes())
	var b := SkillWheelLayout.layout(SkillWheelLayout.fabric_professions(), SkillWheelLayout.fabric_nodes())
	assert_eq(a, b, "same table, same layout")
	assert_eq((a["position"] as Dictionary).size(), SkillWheelLayout.fabric_nodes().size(), "every node is placed")
	assert_eq(SkillWheelLayout.fabric_nodes().size(), GameData.SKILLS.size(), "the wheel has one node per skill")

func _test_on_ray() -> void:
	var lay := SkillWheelLayout.for_fabric()
	var nodes := SkillWheelLayout.fabric_nodes()
	var checked := 0
	for id: String in nodes:
		var aff: Dictionary = nodes[id]["affinity"]
		if aff.size() != 1:
			continue
		var prof := str(aff.keys()[0])
		var ray: Vector2 = (lay["profession_position"] as Dictionary)[prof]
		var p: Vector2 = (lay["position"] as Dictionary)[id]
		assert_true(absf(p.normalized().dot(ray) - 1.0) < 0.0001, "%s lies on %s's ray" % [id, prof])
		checked += 1
	assert_true(checked > 8, "many nodes belong to one profession (%d)" % checked)

func _test_deeper_farther() -> void:
	var lay := SkillWheelLayout.for_fabric()
	var nodes := SkillWheelLayout.fabric_nodes()
	var checked := 0
	for id: String in nodes:
		var n: Dictionary = nodes[id]
		if (n["affinity"] as Dictionary).is_empty():
			continue
		for r in n["requires"]:
			assert_true(float(n["depth"]) > float(nodes[str(r)]["depth"]), "%s is deeper than %s, which it requires" % [id, r])
			checked += 1
	assert_true(checked > 4, "required skills were compared (%d)" % checked)
	var rp: Dictionary = lay["position"]
	assert_true((rp["Enchanting"] as Vector2).length() > (rp["Tracking"] as Vector2).length(), "an advanced skill lies farther out")

func _test_centre_disc() -> void:
	var lay := SkillWheelLayout.for_fabric()
	var nodes := SkillWheelLayout.fabric_nodes()
	var centre := 0
	for id: String in nodes:
		var p: Vector2 = lay["position"][id]
		if (nodes[id]["affinity"] as Dictionary).is_empty():
			centre += 1
			assert_true(p.length() <= float(lay["centre_radius"]), "%s has no affinity and sits in the centre disc" % id)
		else:
			assert_true(p.length() > float(lay["centre_radius"]), "%s has an affinity and sits outside the disc" % id)
	assert_true(centre > 0, "the fabric has skills no profession names (%d nodes)" % centre)

func _test_shared_between() -> void:
	var nodes := {
		"A": {"skill": "A", "depth": 0.5, "affinity": {"P": 0.5, "Q": 0.5}, "requires": []},
		"B": {"skill": "B", "depth": 0.5, "affinity": {"P": 1.0}, "requires": []},
		"C": {"skill": "C", "depth": 0.5, "affinity": {}, "requires": []},
	}
	var lay := SkillWheelLayout.layout(["P", "Q", "R", "S"], nodes)
	var pa: Vector2 = lay["position"]["A"]
	var pp: Vector2 = lay["profession_position"]["P"]
	var pq: Vector2 = lay["profession_position"]["Q"]
	var mid := (pp + pq).normalized()
	assert_true(pa.normalized().dot(mid) > 0.9999, "the shared node sits on the bisector of its professions")
	assert_true((lay["position"]["C"] as Vector2).length() < pa.length(), "a node with no affinity is nearer the centre")

func _test_states() -> void:
	var t: Array = SkillTiers.TIER_ORDER
	assert_eq(SkillWheelView.skill_state("novice", t), SkillWheelView.STATE_AVAILABLE, "a novice skill is available")
	assert_eq(SkillWheelView.skill_state("apprentice", t), SkillWheelView.STATE_UNLOCKED, "a trained skill is unlocked")
	assert_eq(SkillWheelView.profession_state(false, ["master"], "master"), SkillWheelView.PROF_LOCKED, "not unlocked is locked")
	assert_eq(SkillWheelView.profession_state(true, ["master", "expert"], "master"), SkillWheelView.PROF_ACTIVE, "unlocked is active")
	assert_eq(SkillWheelView.profession_state(true, ["master", "master"], "master"), SkillWheelView.PROF_MASTERED, "all master is mastered")

func _test_labels() -> void:
	var rows := SkillWheelView.rows({}, {"Blacksmith": true})
	var tiers: Array = SkillTiers.TIER_ORDER
	for r: Dictionary in rows["nodes"]:
		var name := str(r["name"])
		assert_true(name != "" and not tiers.has(name.to_lower()), "node label %s is not a tier" % name)
		assert_true(not GameData.SKILLS.has(name) or name == I18n.content("skill", name), "node label %s is a name, not an id" % name)
		assert_true(not name.contains(":"), "node label %s carries no node id" % name)
	for r: Dictionary in rows["professions"]:
		assert_true(str(r["name"]) != str(r["id"]) or I18n.content("profession", str(r["id"])) == str(r["id"]), "profession %s is named" % r["id"])

func _test_locales() -> void:
	var cats: Dictionary = I18n.parse_csv(I18n.CATALOG_PATH)["catalog"]
	for loc: String in ["en", "pt_BR"]:
		for key: String in NEW_KEYS:
			assert_true((cats[loc] as Dictionary).has(key) and str(cats[loc][key]) != "", "%s has %s" % [loc, key])

func _view() -> Control:
	var v := SkillWheelView.new()
	var rows := SkillWheelView.rows({"Smithing": "expert"}, {})
	v.set_rows(rows["nodes"], rows["professions"])
	return v

func _test_one_button_per_skill() -> void:
	var v := _view()
	assert_eq(v.nodes.size(), GameData.SKILLS.size(), "one button per skill")
	for id: String in v.nodes:
		var b: Button = v.nodes[id]
		assert_eq(b.text, "", "%s has no text label" % id)
		assert_true(b.icon != null, "%s has its icon" % id)
		assert_eq(b.tooltip_text, I18n.content("skill", id), "%s's tooltip is its name" % id)
		assert_true(GameData.SKILLS.has(id), "%s is a skill, not a skill:tier node" % id)
	assert_eq((v.nodes["Smithing"].get_node("Pips") as Control).get_meta("tier_index"), SkillTiers.TIER_ORDER.find("expert"), "the pips show the tier")
	v.free()

func _test_unique_icons() -> void:
	var seen: Dictionary = {}
	var nodes := SkillWheelLayout.fabric_nodes()
	for id: String in nodes:
		var key := str(nodes[id]["icon"])
		assert_true(not seen.has(key), "icon key %s is unique" % key)
		seen[key] = id
		assert_true(FileAccess.file_exists("res://assets/" + key), "%s has a placeholder at %s" % [id, key])
	var bytes: Dictionary = {}
	for key: String in seen:
		var h := FileAccess.get_file_as_bytes("res://assets/" + key).hex_encode().sha256_text()
		assert_true(not bytes.has(h), "%s does not draw the same as %s" % [key, bytes.get(h, "")])
		bytes[h] = key

func _right_event(pressed: bool, pos: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_RIGHT
	e.pressed = pressed
	e.position = pos
	e.global_position = pos
	return e

func _right_motion(pos: Vector2, rel: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = rel
	e.button_mask = MOUSE_BUTTON_MASK_RIGHT
	return e

func _test_right_click() -> void:
	var v := _view()
	var opened: Array = []
	var selected: Array = []
	v.node_page_requested.connect(func(id: String) -> void: opened.append(id))
	v.node_selected.connect(func(id: String) -> void: selected.append(id))
	v.node_input(_right_event(true, Vector2(10, 10)), "Smithing")
	v.node_input(_right_event(false, Vector2(11, 10)), "Smithing")
	assert_eq(opened, ["Smithing"], "a right click without a drag opens the page")
	assert_eq(selected, [], "a right click does not select")
	var before: Vector2 = v.content.position
	v.node_input(_right_event(true, Vector2(10, 10)), "Mining")
	v.node_input(_right_motion(Vector2(40, 10), Vector2(30, 0)), "Mining")
	v.node_input(_right_event(false, Vector2(40, 10)), "Mining")
	assert_eq(opened, ["Smithing"], "a right drag opens nothing")
	assert_true(v.content.position != before, "a right drag pans the canvas")
	v.select("Smithing")
	assert_eq(selected, ["Smithing"], "a left click selects")
	assert_eq(opened, ["Smithing"], "selecting does not open the page")
	v.free()

func _test_no_overlap() -> void:
	var v := _view()
	var ids: Array = v.nodes.keys()
	ids.sort()
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			var a := Rect2(v.node_center(ids[i]) - SkillWheelView.NODE_SIZE / 2.0, SkillWheelView.NODE_SIZE)
			var b := Rect2(v.node_center(ids[j]) - SkillWheelView.NODE_SIZE / 2.0, SkillWheelView.NODE_SIZE)
			assert_true(not a.intersects(b), "%s and %s icons do not overlap" % [ids[i], ids[j]])
	v.free()

func _test_pan_zoomed() -> void:
	var v := _view()
	v.zoom = 0.4
	var before: Vector2 = v.offset
	v.node_input(_right_event(true, Vector2(10, 10)), "Mining")
	# A node under a 0.4 zoom sees the 30 px mouse move as 75 local px.
	v.node_input(_right_motion(Vector2(40, 10), Vector2(75, 0)), "Mining")
	assert_eq(v.offset - before, Vector2(30, 0), "the canvas follows the mouse 1:1 at zoom 0.4")
	v.free()
