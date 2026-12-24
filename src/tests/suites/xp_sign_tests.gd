extends "res://src/tests/test_support.gd"
## Phase 373 — a small sign when experience is earned: the synced XP is compared with the last view of it, on the host
## and on a client alike, and each skill that rose shows "+N" beside the hotbar for a moment.

const GameRoot := preload("res://src/core/game_root.gd")
const GameSettings := preload("res://src/core/game_settings.gd")
const SkillPage := preload("res://src/character/skill_page.gd")
const SkillsWindow := preload("res://src/ui/skills_window.gd")
const XpSign := preload("res://src/ui/xp_sign.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("xp sign: a client's sync with 5 more XP emits one gain; an unchanged sync none", _test_client_diff)
	_run_test("xp sign: the listen host's own flush emits the same gain, and opening the page between loses none", _test_host_diff)
	_run_test("xp sign: another player's table seeds and announces nothing", _test_owner_change)
	_run_test("xp sign: two gains inside the window are one row with the sum, then it fades out", _test_stack_and_fade)
	_run_test("xp sign: the text is a key with params in every locale; the setting off shows nothing", _test_text_and_setting)

var _gains: Array = []

func _on_gain(skill: String, delta: int) -> void:
	_gains.append([skill, delta])

func _listen() -> void:
	_gains = []
	SkillPage.xp_known = false
	SkillPage.local_xp = {}
	GameBus.own_skill_xp_gained.connect(_on_gain)

func _stop() -> void:
	GameBus.own_skill_xp_gained.disconnect(_on_gain)
	SkillPage.xp_known = false
	SkillPage.local_xp = {}
	SkillPage.xp_owner = ""

func _rig(client: bool) -> Dictionary:
	var root: GameRoot = GameRoot.new()
	root._is_client = client
	var reg := PlayerRegistry.new()
	reg.is_authoritative = not client
	add_child(reg)
	reg.set_local_player("me")
	reg.ensure_player("me")
	root._registry = reg
	root._peer_wiring.root = root
	return { "root": root, "reg": reg }

func _free_rig(r: Dictionary) -> void:
	r["reg"].free()
	r["root"].free()

func _test_client_diff() -> void:
	# What the host's own-state packet carries after a real 5 XP grant.
	var host := _rig(false)
	host["reg"].grant_skill_xp("me", "Mining", 40)
	var first: Dictionary = host["root"]._peer_wiring._own_state_payload("me")["skill_xp"].duplicate()
	host["reg"].grant_skill_xp("me", "Mining", 5)
	var second: Dictionary = host["root"]._peer_wiring._own_state_payload("me")["skill_xp"].duplicate()
	_listen()
	var c := _rig(true)
	var w = c["root"]._peer_wiring
	w.on_own_state_synced({ "skill_xp": first })
	assert_eq(_gains, [], "the first sync only seeds: nothing already earned is announced")
	w.on_own_state_synced({ "skill_xp": second })
	assert_eq(_gains, [["Mining", 5]], "a grant of 5 XP is one gain of 5")
	w.on_own_state_synced({ "skill_xp": second })
	w.on_own_state_synced({ "skill_xp": first })
	assert_eq(_gains.size(), 1, "a sync without a change, or with less, announces none")
	_stop()
	_free_rig(c)
	_free_rig(host)

func _test_host_diff() -> void:
	_listen()
	var r := _rig(false)
	var w = r["root"]._peer_wiring
	w.tick(w.ATTR_SYNC_SEC + 0.1)
	r["reg"].grant_skill_xp("me", "Mining", 5)
	assert_eq(_gains, [], "nothing before the flush")
	w.tick(w.ATTR_SYNC_SEC + 0.1)
	assert_eq(_gains, [["Mining", 5]], "the flush announces it once")
	r["reg"].grant_skill_xp("me", "Mining", 3)
	SkillsWindow.sync_xp(r["reg"], "me")
	w.tick(w.ATTR_SYNC_SEC + 0.1)
	assert_eq(_gains, [["Mining", 5], ["Mining", 3]], "a page that read the XP early announces it, and the flush does not repeat it")
	_stop()
	_free_rig(r)

func _test_owner_change() -> void:
	_listen()
	SkillPage.take_xp({ "Mining": 10 }, "a")
	assert_eq(SkillPage.take_xp({ "Mining": 90000 }, "b"), [], "another character's tiers are not announced")
	assert_eq(_gains, [], "nor their XP")
	SkillPage.take_xp({ "Mining": 90001, "Smithing": 2 }, "b")
	assert_eq(_gains, [["Mining", 1], ["Smithing", 2]], "from then on each skill that rose is")
	_stop()

func _test_stack_and_fade() -> void:
	var sign := XpSign.new()
	add_child(sign)
	GameBus.own_skill_xp_gained.emit("Mining", 5)
	sign.advance(1.0)
	GameBus.own_skill_xp_gained.emit("Mining", 7)
	assert_eq(sign.shown(), { "Mining": 12 }, "one row with the sum")
	assert_eq(sign.get_child_count(), 1, "one row on screen")
	sign.advance(1.0)
	assert_eq(sign.shown(), { "Mining": 12 }, "the second gain kept it up")
	sign.advance(XpSign.SHOW_SECONDS)
	assert_eq(sign.shown(), {}, "and then it is gone")
	assert_eq(sign.get_child_count(), 0, "with its row")
	assert_false(sign.is_processing(), "an empty sign costs no frame")
	for skill in ["Mining", "Smithing", "Archery", "Fishing", "Foraging"]:
		sign.add_gain(skill, 1)
	assert_eq(sign.shown().size(), XpSign.MAX_ROWS, "the rows are bounded")
	assert_false(sign.shown().has("Mining"), "the oldest gave way")
	assert_eq(sign.mouse_filter, Control.MOUSE_FILTER_IGNORE, "it never takes the mouse")
	sign.free()

func _test_text_and_setting() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for loc: String in cats:
		for key in ["hud.xp_gain", "hud.xp_gain_named", "options.xp_sign"]:
			assert_true(str(cats[loc].get(key, "")) != "", "%s has %s" % [loc, key])
		assert_true(str(cats[loc]["hud.xp_gain"]).contains("{0}"), "%s: the amount is a param" % loc)
	assert_eq(GameSettings.SPEC["xp_sign"]["default"], true, "on by default")
	var was: Variant = GameSettings.get_value("xp_sign")
	var sign := XpSign.new()
	add_child(sign)
	GameSettings.set_value("xp_sign", true, null, false, false)
	sign.add_gain("Mining", 5)
	assert_true(sign.text_of("Mining") in [I18n.t("hud.xp_gain", [5]), I18n.t("hud.xp_gain_named", [5, I18n.content("skill", "Mining")])], "the row's text (%s)" % sign.text_of("Mining"))
	sign.advance(10.0)
	GameSettings.set_value("xp_sign", false, null, false, false)
	sign.add_gain("Mining", 5)
	assert_eq(sign.shown(), {}, "the setting off shows nothing")
	GameSettings.set_value("xp_sign", was, null, false, false)
	sign.free()
