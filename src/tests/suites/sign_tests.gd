extends "res://src/tests/test_support.gd"
## Phase 351 — signs.

const SignSlice := preload("res://src/world/sign_slice.gd")
const SignRules := preload("res://src/world/sign_rules.gd")
const SignWiring := preload("res://src/world/sign_wiring.gd")
const SignWindow := preload("res://src/ui/sign_window.gd")
const InteractTarget := preload("res://src/player/interact_target.gd")
const I18n := preload("res://src/core/i18n.gd")

const NEW_KEYS := ["sign.title", "sign.save", "sign.close", "sign.hint", "sign.blank", "sign.saved", "sign.cleared",
	"sign.refused.no_sign", "sign.refused.not_owner", "sign.refused.far", "sign.refused.too_long", "sign.refused.rate",
	"sign.refused.muted", "sign.refused.not_admin", "chat.usage.clearsign"]

func register() -> void:
	_run_test("signs: the owner writes; a stranger, a far hand, a long text and a flood are refused", _test_write)
	_run_test("signs: a clan's sign is its members' to write and its officers' to take down", _test_clan)
	_run_test("signs: the text survives a save and load and goes with the sign", _test_persist)
	_run_test("signs: a sign's text reaches a peer whose interest area holds it, and no far one", _test_interest)
	_run_test("signs: a writer over the rate is told so, once for a flood", _test_rate_told)
	_run_test("signs: the window edits for the owner and only reads for others; E offers it", _test_window)
	_run_test("signs: the sign item, its recipe and its placeholders exist", _test_assets)
	_run_test("signs: every new key exists in en and pt_BR", _test_keys)


func _clans_stub() -> Object:
	var s := GDScript.new()
	s.source_code = """extends RefCounted
var member := { "a": "c1", "b": "c1" }
func clan_of(p: String) -> String: return str(member.get(p, ""))
func may(p: String, _perm: String) -> bool: return p == "a"
"""
	s.reload()
	return s.new()

## A slice with a sign "s1" at the origin owned by "a"; `at` is where each player stands.
func _sign_slice() -> Dictionary:
	var at := { "a": Vector3(1, 0, 0), "b": Vector3(1, 0, 0) }
	var now := [0.0]
	var slice: Node = SignSlice.new()
	slice.position_of = func(p: String) -> Variant: return at.get(p)
	slice.sign_pos = func(_id: String) -> Variant: return Vector3.ZERO
	slice.mono_sec = func() -> float: return now[0]
	slice.clans = _clans_stub()
	slice.register("s1", "a")
	return { "s": slice, "at": at, "now": now }

func _test_write() -> void:
	var rig := _sign_slice()
	var s: Node = rig["s"]
	assert_eq(s.set_text("a", "s1", "Oakhold\nMarket this way"), "", "the owner writes")
	assert_eq(s.text_of("s1"), "Oakhold\nMarket this way", "and it is kept")
	assert_eq(s.set_text("b", "s1", "mine now"), "not_owner", "a stranger may not")
	assert_eq(s.set_text("a", "s9", "x"), "no_sign", "no such sign")
	rig["at"]["a"] = Vector3(20, 0, 0)
	assert_eq(s.set_text("a", "s1", "x"), "far", "out of reach")
	rig["at"].erase("a")
	assert_eq(s.set_text("a", "s1", "x"), "far", "an unknown position fails closed")
	rig["at"]["a"] = Vector3(1, 0, 0)
	var r := SignRules.rules()
	assert_eq(s.set_text("a", "s1", "x".repeat(int(r["maxCharsPerLine"]) + 1)), "too_long", "a long line")
	assert_eq(s.set_text("a", "s1", "1\n".repeat(int(r["maxLines"])) + "more"), "too_long", "too many lines")
	assert_eq(s.set_text("a", "s1", "x".repeat(100000)), "too_long", "a huge text")
	assert_eq(s.text_of("s1"), "Oakhold\nMarket this way", "a refusal changes nothing")
	assert_eq(s.set_text("a", "s1", "a" + String.chr(0x202E) + "b" + String.chr(9) + String.chr(0x2067) + "c\n\n"), "", "written")
	assert_eq(s.text_of("s1"), "abc", "control and bidi-override characters are removed")
	for i in int(r["editsPerMinute"]) - 2:
		assert_eq(s.set_text("a", "s1", "n%d" % i), "", "under the rate")
	assert_eq(s.set_text("a", "s1", "one too many"), "rate", "over the rate")
	rig["now"][0] = 61.0
	assert_eq(s.set_text("a", "s1", "later"), "", "a minute later again")
	s.muted = func(_p: String) -> bool: return true
	assert_eq(s.set_text("a", "s1", "muted"), "muted", "a muted player does not write")
	assert_eq(s.clear("s1"), "later", "an admin's clear returns what was there")
	assert_eq(s.text_of("s1"), "", "and empties it")
	assert_eq(s.clear("s1"), null, "nothing left to clear")
	assert_eq(s.pickup_refusal("b", "s1"), "not_owner", "a stranger does not take it down")
	assert_eq(s.pickup_refusal("a", "s1"), "", "the owner does")
	s.free()

func _test_clan() -> void:
	var rig := _sign_slice()
	var s: Node = rig["s"]
	assert_true(s.register("s2", "a", true), "placed for the clan")
	assert_eq(s.set_text("b", "s2", "ours"), "", "a member writes")
	assert_eq(s.pickup_refusal("b", "s2"), "clan_role", "a member without the role does not take it down")
	assert_eq(s.pickup_refusal("a", "s2"), "", "one with it does")
	s.clans.member.erase("b")
	assert_eq(s.set_text("b", "s2", "gone"), "not_owner", "whoever leaves loses the right at once")
	s.clan_disbanded("c1", "a")
	s.clans.member.clear()
	assert_true(s.is_owner("a", "s2"), "a disbanded clan's sign goes to its last member")
	s.release_owner("a")
	assert_false(s.is_owner("a", "s2"), "a deleted character owns nothing")
	s.free()

func _test_persist() -> void:
	var rig := _sign_slice()
	var s: Node = rig["s"]
	s.set_text("a", "s1", "Road to the ford")
	var data: Variant = JSON.parse_string(JSON.stringify(s.to_data()))
	var s2: Node = SignSlice.new()
	s2.from_data(data)
	assert_eq(s2.text_of("s1"), "Road to the ford", "the text survives a save and load")
	assert_true(s2.is_owner("a", "s1"), "with its owner")
	s2.from_data(data, func(_id: String) -> bool: return false)
	assert_false(s2.has("s1"), "a record whose station is gone is dropped")
	s2.from_data({ "s1": 5, 3: {}, "s2": { "text": "x".repeat(500) + "\n1\n2\n3\n4\n5" } })
	assert_eq(s2.ids(), ["s2"], "junk is dropped")
	assert_true(s2.text_of("s2").split("\n").size() <= int(SignRules.rules()["maxLines"]), "a saved text is clipped")
	s2.from_data(null)
	assert_eq(s2.ids(), [], "an old save without signs loads with none")
	s.forget("s1")
	assert_eq(s.text_of("s1"), "", "dismantling removes the text")
	s.free()
	s2.free()

func _test_interest() -> void:
	var rig := _sign_slice()
	var s: Node = rig["s"]
	s.set_text("a", "s1", "Here")
	var stubs := GDScript.new()
	stubs.source_code = """extends RefCounted
var sent: Array = []
var _registry: Object = self
var _networking: Object = self
var _signs: Node
func get_online_player_ids() -> Array: return ["a", "far"]
func get_peer_id(p: String) -> int: return 2 if p == "a" else 3
func has_last_known_state(_peer: int) -> bool: return true
func in_aoi(peer: int, at: Vector3) -> bool: return peer == 2 and at.length() < 100.0
func send_own_state(peer: int, data: Dictionary) -> void: sent.append([peer, data])
"""
	stubs.reload()
	var world: Object = stubs.new()
	world._signs = s
	var w: RefCounted = _wiring_on(world)
	w.sync_peers()
	assert_eq(world.sent.size(), 1, "one packet: the far peer is sent nothing")
	assert_eq(int(world.sent[0][0]), 2, "to the near peer")
	assert_eq(world.sent[0][1]["signs"]["s1"], { "t": "Here", "m": true }, "text and whether it is theirs")
	w.sync_peers()
	assert_eq(world.sent.size(), 1, "unchanged: nothing is sent again")
	s.set_text("a", "s1", "There")
	w.sync_peers()
	assert_eq(world.sent.size(), 2, "a change goes out")
	w.apply_own_view(world.sent[1][1])
	assert_eq(w.synced["s1"]["t"], "There", "a client adopts it")
	var label := SignWiring.make_label()
	assert_eq(label.auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "player text is never translated")
	assert_eq(label.visibility_range_end, float(SignRules.rules()["labelMetres"]), "drawn within a fixed distance")
	label.free()
	s.free()

func _test_rate_told() -> void:
	var rig := _sign_slice()
	var stub := GDScript.new()
	stub.source_code = "extends RefCounted\nvar _is_client := false\nvar _signs: Node\n"
	stub.reload()
	var world: Object = stub.new()
	world._signs = rig["s"]
	var w: RefCounted = _wiring_on(world)
	var told: Array = []
	var cb := func(key: String, _args: Array, target: String) -> void: told.append([key, target])
	GameBus.system_message.connect(cb)
	var allowed := int(SignRules.rules()["editsPerMinute"])
	for i in allowed + 5:
		w._on_intent("s1", "n%d" % i, "a")
	GameBus.system_message.disconnect(cb)
	assert_eq(told.filter(func(t: Array) -> bool: return t[0] == "sign.saved").size(), allowed, "each kept text is confirmed")
	assert_eq(told.filter(func(t: Array) -> bool: return t == ["sign.refused.rate", "a"]).size(), 1, "the lost ones are answered, once")
	(rig["s"] as Node).free()

## `sync_peers` and `apply_own_view` only read `root._registry`, `root._networking` and `root._signs`.
func _wiring_on(world: Object) -> RefCounted:
	var script := GDScript.new()
	var source := (SignWiring as GDScript).source_code
	source = source.replace("extends \"res://src/core/wiring.gd\"", "extends RefCounted\nvar root: Object\nconst GameRoot := preload(\"res://src/core/game_root.gd\")\nfunc connect_bus(_s: Signal, _c: Callable) -> void:\n\tpass")
	script.source_code = source
	script.reload()
	var w: RefCounted = script.new()
	w.root = world
	return w

func _test_window() -> void:
	var w := SignWindow.new()
	add_child(w)
	var got: Array = []
	w.saved.connect(func(id: String, text: String) -> void: got.append([id, text]))
	w.open("s1", "sign.title", true)
	w.set_typed("ui.hello")
	w.save()
	assert_eq(got, [["s1", "ui.hello"]], "the owner's typed lines are sent as written")
	w.open("s1", "sign.title", false)
	assert_eq(w.shown(), "sign.title", "a reader sees the text as written, never translated")
	w.save()
	assert_eq(got.size(), 1, "and cannot save")
	w.free()
	var near := InteractTarget.gather(Vector3.ZERO, [{ "id": "s1", "type": "sign", "position": Vector3(1, 0, 0) }], [])
	assert_eq(str(near[0]["kind"]) if near.size() == 1 else "", "station", "E offers the sign")
	assert_true(ChatCommands.is_admin_command("clearsign"), "/clearsign is an admin's")

func _test_assets() -> void:
	assert_true(GameData.ITEMS.has("Sign") and GameData.RECIPES.has("RecipeSign"), "the item and its recipe")
	for path in ["res://assets/models/items/Sign.glb.raw", "res://assets/icons/items/Sign.png.raw", "res://assets/textures/items/Sign.png.raw"]:
		assert_true(FileAccess.file_exists(path), path)

func _test_keys() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for k in NEW_KEYS:
		for loc in ["en", "pt_BR"]:
			assert_true(str((cats[loc] as Dictionary).get(k, "")) != "", "%s has a %s string" % [k, loc])
