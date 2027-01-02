extends "res://src/tests/test_support.gd"
## Phase 342 — exploring, sailing, trading and leading grow Cartography, Navigation, Trade and Leadership, each up to the
## cap of its fabric row: driven through the slices' own signals and the host's `MotionGuard`, never a client's word.

const GameRoot := preload("res://src/core/game_root.gd")
const Deeds := preload("res://src/character/deeds.gd")
const DeedsWiring := preload("res://src/character/deeds_wiring.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")
const PersistenceSliceScript := preload("res://src/persistence/persistence_slice.gd")
const ClanSlice := preload("res://src/clan/clan_slice.gd")
const VehicleSlice := preload("res://src/world/vehicle_slice.gd")
const MotionGuard := preload("res://src/networking/motion_guard.gd")
const ProfessionSlice := preload("res://src/crafting/profession_slice.gd")
const SkillPage := preload("res://src/character/skill_page.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("deeds: walking into a new discovery cell grants Cartography once; coming back grants none", _test_discover)
	_run_test("deeds: a waystone jump, a teleport and a respawn into a new cell grant nothing; walking on does", _test_jumps)
	_run_test("deeds: the host's motion guard counts the arrivals that were no travel", _test_guard_counts)
	_run_test("deeds: the cells survive a save and load, an old save loads none, a forged one is bounded", _test_record)
	_run_test("deeds: a boat steered by a player grants Navigation per kilometre up to the day's cap; walking none", _test_voyage)
	_run_test("deeds: a completed trade grants Trade to both; past the partner's daily cap none, the next day again", _test_trade)
	_run_test("deeds: a trade between two characters of one key grants nothing", _test_same_key)
	_run_test("deeds: a market sale grants its seller, away or not, and keeps an absent seller's pack", _test_market)
	_run_test("deeds: ratified proposals grant their author Leadership until can_form_guild lets them", _test_proposal)
	_run_test("deeds: a recruit grants the inviter once; leaving and joining again grants nothing", _test_recruit)
	_run_test("deeds: a client's world grants nothing", _test_client)
	_run_test("deeds: every row has a cap and a way to earn it on the skill page, in both locales", _test_rows)

## A host root with the deeds wiring connected: "host" at this machine, `n` minted players on peers 5, 6, ...
func _rig(n: int = 2) -> Dictionary:
	var root := GameRoot.new()
	root._is_client = false
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	root._registry = reg
	root._clock.time_days = 10.0
	var ids: Array = []
	for i in n:
		ids.append(reg.resolve_identity(5 + i, ""))
	var w: DeedsWiring = root._deeds_wiring
	w.wire(root)
	return { "root": root, "reg": reg, "w": w, "ids": ids }

func _free_rig(r: Dictionary) -> void:
	r["w"].unwire()
	r["reg"].free()
	r["root"].free()

func _xp(kind: String) -> int:
	return int(WorkSkills.row(kind)["xp"])

func _at(x: float, z: float = 10.0) -> Dictionary:
	return WorldPos.from_world(x, 5.0, z)

## Walk `pid` from `from` to `to` along x, a sample every 20 m.
func _walk(w: DeedsWiring, pid: String, from: float, to: float) -> void:
	var x := from
	w.sample(pid, _at(x))
	while x != to:
		x = move_toward(x, to, 20.0)
		w.sample(pid, _at(x))

func _test_discover() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var p: String = r["ids"][0]
	var cell := float(WorkSkills.limits("discover")["cellMetres"])
	_walk(r["w"], p, 10.0, 100.0)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 0, "the cell a player starts in was not travelled into")
	_walk(r["w"], p, 100.0, cell + 10.0)
	assert_eq(reg.get_skill_xp(p, "Cartography"), _xp("discover"), "walking into the next cell grants the row's XP")
	_walk(r["w"], p, cell + 10.0, 10.0)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 2 * _xp("discover"), "the first cell pays once it is walked into")
	_walk(r["w"], p, 10.0, cell + 10.0)
	_walk(r["w"], p, cell + 10.0, 10.0)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 2 * _xp("discover"), "coming back pays nothing")
	assert_eq(reg.get_skill_xp(r["ids"][1], "Cartography"), 0, "nobody else gains")
	var d := {}
	var limits := { "cap": 3, "cellMetres": 256 }
	var paid := 0
	for i in 10:
		paid += int(Deeds.discover(d, "%d,0" % i, limits))
	assert_eq(paid, 3, "the cap bounds what is paid")
	assert_eq((d["cells"] as Dictionary).size(), 3, "and what is kept")
	_free_rig(r)

func _test_jumps() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var w: DeedsWiring = r["w"]
	var p: String = r["ids"][0]
	w.sample(p, _at(10.0), 0)
	w.sample(p, _at(50000.0), 1)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 0, "a waystone jump into a new cell grants nothing")
	w.sample(p, _at(250.0), 2)
	w.sample(p, _at(260.0), 3)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 0, "nor does a respawn a few metres over the border")
	w.sample(p, _at(90000.0), 3)
	assert_eq(reg.get_skill_xp(p, "Cartography"), 0, "nor a move no body could travel")
	w.sample("host", _at(250.0))
	GameBus.player_respawned.emit(Vector3(260.0, 5.0, 10.0))
	w.sample("host", _at(260.0))
	w.sample("host", _at(250.0))
	assert_eq(reg.get_skill_xp("host", "Cartography"), _xp("discover"), "the host's own respawn pays nothing, its walk back does")
	GameBus.player_teleport.emit(_at(520.0))
	w.sample("host", _at(520.0))
	assert_eq(reg.get_skill_xp("host", "Cartography"), _xp("discover"), "nor does its teleport")
	w.sample(p, _at(90000.0), 3)
	_walk_on(w, p, 90000.0)
	assert_eq(reg.get_skill_xp(p, "Cartography"), _xp("discover"), "walking on from where the jump ended pays")
	_free_rig(r)

func _walk_on(w: DeedsWiring, p: String, from: float) -> void:
	var cell := float(WorkSkills.limits("discover")["cellMetres"])
	var x := from
	while floori(x / cell) == floori(from / cell):
		x += 20.0
		w.sample(p, _at(x), 3)

func _test_guard_counts() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([5]))
	n.peer_speed_cap = func(_peer: int) -> float: return 6.0
	_key_peer(n, 5)
	n.set_player_id(5, "player_5_1_cafe")
	var guard: MotionGuard = n._m2.motion
	guard.places_of = func(_peer: int) -> Array: return [Vector3(0.0, 2.0, 900.0)]
	var say := func(x: float, z: float) -> void: n._route_c2h(5, { "type": "player_moved", "position": [x, 2.0, z] })
	say.call(0.0, 0.0)
	say.call(1.0, 0.0)
	assert_eq(int(guard.jumps.get(5, 0)), 0, "a walk is no jump")
	say.call(0.0, 900.0)
	assert_eq(int(guard.jumps.get(5, 0)), 1, "a respawn at the bed is one")
	guard.note_teleport(5, WorldPos.from_world(5000.0, 2.0, 0.0))
	say.call(5000.0, 0.0)
	assert_eq(int(guard.jumps.get(5, 0)), 2, "so is the arrival of a host teleport")
	guard.walked = func(_peer: int) -> bool: return true
	say.call(5001.0, 0.0)
	assert_eq(int(guard.jumps.get(5, 0)), 3, "a respawn within the walking budget counts too")
	guard.walked = Callable()
	say.call(9000.0, 0.0)
	assert_eq(int(guard.jumps.get(5, 0)), 3, "a refused jump moved nobody")
	guard.forget(5)
	assert_true(guard.jumps.is_empty(), "a leaving peer's count goes")
	n.free()

func _test_record() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var p: String = r["ids"][0]
	_walk(r["w"], p, 10.0, 600.0)
	var had := reg.get_skill_xp(p, "Cartography")
	assert_eq(had, 2 * _xp("discover"), "two new cells")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(reg.get_player_data(p)))
	var reg2 := PlayerRegistry.new()
	add_child(reg2)
	reg2.apply_player_data(p, saved)
	assert_eq((reg2.get_record(p)["deeds"]["cells"] as Dictionary).size(), 2, "both cells come back from the save")
	r["root"]._registry = reg2
	r["w"].forget(p)
	_walk(r["w"], p, 10.0, 600.0)
	assert_eq(reg2.get_skill_xp(p, "Cartography"), had, "walking there again after a restart pays nothing")
	var old := saved.duplicate(true)
	old["record_version"] = 2
	assert_eq(RecordSanitize.migrate_record(old)["deeds"], {}, "a version-2 record has none")
	old.erase("record_version")
	old.erase("deeds")
	assert_eq(RecordSanitize.migrate_record(old)["deeds"], {}, "nor has an older one")
	var cells := { 7: 1, "": 1, "x".repeat(500): 1 }
	for i in Deeds.MAX_CELLS + 50:
		cells["%d,1" % i] = 1
	var clean := Deeds.sanitize({ "cells": cells, "trade": { "a": "junk", "b": [3, 2] }, "voyage": { "day": "x", "km": -4, "metres": INF },
		"lead": { "day": 2, "recruits": [] }, "junk": 1 })
	assert_eq((clean["cells"] as Dictionary).size(), Deeds.MAX_CELLS, "a hand-edited set is bounded")
	assert_eq(clean["trade"], { "b": [3, 2] }, "a malformed partner is dropped")
	assert_eq(clean["voyage"], { "day": 0, "km": 0, "metres": 0.0 }, "bad numbers read as none")
	assert_eq(clean["lead"], { "day": 2, "count": 0, "recruits": {} }, "a malformed recruit list reads as none")
	assert_false(clean.has("junk"), "unknown keys go")
	assert_eq(Deeds.sanitize("junk"), {}, "junk is no record")
	assert_true(int(WorkSkills.limits("discover")["cap"]) <= Deeds.MAX_CELLS, "the fabric's cap fits the bound")
	reg2.free()
	_free_rig(r)

func _test_voyage() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var p: String = r["ids"][0]
	var v: Node = VehicleSlice.new()
	v.depth_at = func(_x: float, _z: float) -> float: return 5.0
	v.level_at = func(_x: float, _z: float) -> float: return 0.0
	var at := [Vector3(10.0, 0.0, 10.0)]
	v.player_pos = func(pid: String) -> Variant: return at[0] if pid == p else null
	add_child(v)
	var vid: String = v.place(p, "boat", at[0], 0.0)
	assert_eq(v.board(p, vid), "", "the owner boards")
	var speed := 6.0
	var cap := int(WorkSkills.limits("voyage")["cap"])
	# The helm's reports lead the boat; each step moves it 60 m.
	var sail := func(metres: float) -> void:
		for i in roundi(metres / (speed * 10.0)):
			at[0] = at[0] + Vector3(speed * 10.0, 0.0, 0.0)
			v.step(10.0)
	sail.call(960.0)
	assert_eq(reg.get_skill_xp(p, "Navigation"), 0, "less than a kilometre pays nothing yet")
	sail.call(120.0)
	assert_eq(reg.get_skill_xp(p, "Navigation"), _xp("voyage"), "the first kilometre at the helm pays")
	sail.call(1000.0 * (cap + 2))
	assert_eq(reg.get_skill_xp(p, "Navigation"), cap * _xp("voyage"), "the day's cap stops it")
	r["root"]._clock.time_days += 1.0
	sail.call(1020.0)
	assert_eq(reg.get_skill_xp(p, "Navigation"), (cap + 1) * _xp("voyage"), "the next in-game day pays again")
	var clock := WorldClock.new()
	var day_metres := float(preload("res://src/world/vehicle_rules.gd").spec("boat").get("waterSpeed", 0.0)) * clock.day_seconds()
	assert_true(day_metres > cap * 1000.0, "a boat can reach the cap within a day, so it binds")
	v.disembark(p)
	var before := reg.get_skill_xp(p, "Navigation")
	sail.call(3000.0)
	_walk(r["w"], p, 10.0, 3000.0)
	assert_eq(reg.get_skill_xp(p, "Navigation"), before, "walking grants none")
	v.free()
	_free_rig(r)

func _swap(t: TradeSlice, a: String, b: String) -> bool:
	var id := t.start_trade(a, b)
	t.propose(id, a, { "wolf_fang": 1 }, {})
	t.propose(id, b, {}, { "wolf_fang": 1 })
	t.accept(id, a)
	t.accept(id, b)
	return str(t.get_trade(id).get("state", "")) == "completed"

func _trade_slice(r: Dictionary, parties: Array) -> TradeSlice:
	var t := TradeSlice.new()
	add_child(t)
	for p: String in parties:
		var inv: Node = r["reg"].get_inventory(p)
		inv.add_item("wolf_fang", 10)
		t.set_party_inventory(p, inv)
	return t

func _test_trade() -> void:
	var r := _rig(3)
	var reg: PlayerRegistry = r["reg"]
	var a: String = r["ids"][0]
	var b: String = r["ids"][1]
	var t := _trade_slice(r, r["ids"])
	assert_true(_swap(t, a, b), "the trade completes")
	assert_eq([reg.get_skill_xp(a, "Trade"), reg.get_skill_xp(b, "Trade")], [_xp("trade"), _xp("trade")], "both sides gain")
	var empty := t.start_trade(a, b)
	t.propose(empty, a, {}, {})
	t.propose(empty, b, {}, {})
	t.accept(empty, a)
	t.accept(empty, b)
	assert_eq(str(t.get_trade(empty).get("state", "")), "completed", "two empty offers complete")
	assert_eq(reg.get_skill_xp(a, "Trade"), _xp("trade"), "and pay nothing")
	var cap := int(WorkSkills.limits("trade")["cap"])
	for i in cap + 1:
		assert_true(_swap(t, a, b), "trading goes on")
	assert_eq(reg.get_skill_xp(a, "Trade"), cap * _xp("trade"), "past the partner's daily cap it pays nothing")
	assert_true(_swap(t, a, r["ids"][2]), "a trade with someone else")
	assert_eq(reg.get_skill_xp(a, "Trade"), (cap + 1) * _xp("trade"), "still pays")
	r["root"]._clock.time_days += 1.0
	_swap(t, a, b)
	assert_eq(reg.get_skill_xp(a, "Trade"), (cap + 2) * _xp("trade"), "and so does the first partner the next day")
	t.set("_registry", reg)
	assert_eq(t._fee_tier(), "novice", "no recorded tier: the slice's own table")
	reg.record_skill("host", "Trade", "journeyman")
	assert_eq(t._fee_tier(), "journeyman", "the broker fee follows the tier trading earned")
	t.free()
	_free_rig(r)

func _test_same_key() -> void:
	var r := _rig(0)
	var reg: PlayerRegistry = r["reg"]
	var a := reg.resolve_identity(5, "")
	var b := reg.resolve_identity(6, "")
	assert_true(reg.roster.set_key(reg.accounts.account_of(a), "ed25519:" + "ab".repeat(32)), "one account has a key")
	assert_false(r["w"].same_player(a, b), "two players are two")
	var twin := "player_9_9_beef"
	reg.ensure_player(twin)
	assert_true(reg.roster.add_character(reg.accounts.account_of(a), twin), "a second character of the first account")
	assert_true(r["w"].same_player(a, twin), "two characters of one account are one player")
	var offers := { a: { "give": { "wolf_fang": 1 }, "want": {} } }
	GameBus.trade_completed.emit({ "parties": [a, twin], "offers": offers })
	GameBus.market_sold.emit(a, twin)
	GameBus.clan_recruited.emit("clan_1", twin, a)
	assert_eq([reg.get_skill_xp(a, "Trade"), reg.get_skill_xp(twin, "Trade"), reg.get_skill_xp(a, "Leadership")], [0, 0, 0], "nothing between them pays")
	GameBus.trade_completed.emit({ "parties": [a, b], "offers": offers })
	assert_eq(reg.get_skill_xp(a, "Trade"), _xp("trade"), "a trade with another player does")
	_free_rig(r)

func _test_market() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var seller: String = r["ids"][0]
	var buyer: String = r["ids"][1]
	var per: Node = PersistenceSliceScript.new()
	add_child(per)
	var per_dir := _fresh_region_dir("deeds342")
	per.server_save_dir = per_dir
	r["root"]._persistence = per
	reg.set_record_loader(per.load_player)
	var m := MarketSlice.new()
	add_child(m)
	reg.get_inventory(seller).add_item("wolf_fang", 9)
	for p: String in [seller, buyer]:
		m.set_party_inventory(p, reg.get_inventory(p))
	var first := m.list_item(seller, "wolf_fang", 1, 2.0)
	var second := m.list_item(seller, "wolf_fang", 1, 2.0)
	assert_true(bool(m.buy(first, buyer)["success"]), "the sale goes through")
	assert_eq(reg.get_skill_xp(seller, "Trade"), _xp("trade"), "a sale grants the seller")
	assert_eq(reg.get_skill_xp(buyer, "Trade"), 0, "and not the buyer")
	# The seller leaves; a later sale is written to their record on disk.
	per.save_player(seller, reg.get_player_data(seller))
	reg.unbind_peer(5)
	m.clear_party_inventory(seller)
	_evict_and_free(reg, seller)
	var gone: Array = []   # no frame elapses to free the pack the wiring's own eviction queues
	reg.child_exiting_tree.connect(func(n: Node) -> void: gone.append(n))
	assert_true(bool(m.buy(second, buyer)["success"]), "a sale while the seller is away")
	assert_false(reg.has_player(seller), "leaves no record of theirs in memory")
	var disk: Dictionary = per.load_player(seller)
	assert_eq(int(disk["skill_xp"]["Trade"]), 2 * _xp("trade"), "the XP is in their saved record")
	assert_eq(int(disk["inventory"].get("wolf_fang", 0)), 7, "beside the pack they left with")
	# A sale that raises an away seller's tier keeps the professions their record already holds.
	var professions := ProfessionSlice.new()
	add_child(professions)
	professions.player_registry = reg
	r["root"]._professions = professions
	var record: Dictionary = per.load_player(seller)
	record["professions"] = { "Blacksmith": true }
	record["skill_xp"]["Trade"] = int(WorkSkills.tiers()["apprentice"]) - 1
	per.save_player(seller, record)
	var kept: Array = []
	var third := m.list_item(buyer, "wolf_fang", 1, 2.0)
	assert_true(third != "", "a listing to bring the seller's sale along")
	GameBus.skill_tier_recorded.connect(func(pid: String, _s: String, _t: String) -> void: kept.append(professions.get_unlocked(pid)), CONNECT_ONE_SHOT)
	GameBus.market_sold.emit(seller, buyer)
	assert_eq(kept, [{ "Blacksmith": true }], "the set is loaded while the tier is recorded")
	assert_eq(per.load_player(seller)["professions"], { "Blacksmith": true }, "and saved unchanged")
	assert_true(professions.get_unlocked(seller).is_empty(), "then let go")
	r["root"]._professions = null
	professions.free()
	GameBus.market_sold.emit("merchant", buyer)
	assert_false(reg.has_player("merchant"), "a seller with no record is not given one")
	for n: Node in gone:
		n.free()
	m.free()
	per.free()
	_wipe_dir(per_dir)
	_free_rig(r)

func _test_proposal() -> void:
	var r := _rig()
	var reg: PlayerRegistry = r["reg"]
	var author: String = r["ids"][0]
	var g := ProposalSlice.new()
	add_child(g)
	r["root"]._proposal = g
	g.set_quorum(1)
	assert_false(g.can_form_guild(reg.get_skill_tier(author, "Leadership")), "a new player may not form a guild")
	var ratify := func(who: String) -> void:
		g.vote(g.submit_proposal(who, "A road", "To the lake"), r["ids"][1], "for")
	ratify.call(author)
	assert_eq(reg.get_skill_xp(author, "Leadership"), _xp("lead"), "a ratified proposal grants its author")
	assert_eq(reg.get_skill_xp(r["ids"][1], "Leadership"), 0, "and not its voter")
	var cap := int(WorkSkills.limits("lead")["cap"])
	for i in cap + 2:
		ratify.call(author)
	assert_eq(reg.get_skill_xp(author, "Leadership"), cap * _xp("lead"), "up to the day's cap")
	var days := 0
	while reg.get_skill_xp(author, "Leadership") < int(WorkSkills.tiers()["apprentice"]) and days < 50:
		days += 1
		r["root"]._clock.time_days += 1.0
		ratify.call(author)
	assert_true(g.can_form_guild(reg.get_skill_tier(author, "Leadership")), "enough of it lets them form one")
	ratify.call("player")
	assert_eq(reg.get_skill_xp("host", "Leadership"), _xp("lead"), "the host's own player is named by its bucket")
	# The author's own other characters do not ratify for pay, and one player's characters count once.
	g.set_quorum(2)
	r["root"]._clock.time_days += 1.0
	var voter: String = r["ids"][1]
	var alts: Array = []
	for i in 2:
		var alt := "player_9_%d_beef" % i
		reg.ensure_player(alt)
		assert_true(reg.roster.add_character(reg.accounts.account_of(author if i == 0 else voter), alt), "an alt")
		alts.append(alt)
	var had := reg.get_skill_xp(author, "Leadership")
	for pair: Array in [[alts[0], voter], [voter, alts[1]]]:
		var pid := g.submit_proposal(author, "A road", "To the lake")
		for who: String in pair:
			g.vote(pid, who, "for")
	assert_eq(reg.get_skill_xp(author, "Leadership"), had, "alts add nothing to the quorum")
	var fair := g.submit_proposal(author, "A road", "To the lake")
	g.vote(fair, voter, "for")
	g.vote(fair, "player", "for")
	assert_eq(reg.get_skill_xp(author, "Leadership"), had + _xp("lead"), "two other players do")
	g.free()
	_free_rig(r)

func _test_recruit() -> void:
	var r := _rig(3)
	var reg: PlayerRegistry = r["reg"]
	var boss: String = r["ids"][0]
	var recruit: String = r["ids"][1]
	var s := ClanSlice.new()
	s.registry = reg
	s.day_now = func() -> float: return r["root"]._clock.time_days
	add_child(s)
	r["root"]._clans = s
	assert_eq(s.found(boss, "Oakhold"), "", "a clan")
	var id := s.clan_of(boss)
	assert_eq(s.invite(boss, recruit), "", "an invite")
	assert_eq(reg.get_skill_xp(boss, "Leadership"), 0, "an invite alone pays nothing")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(s.to_data()))
	s.from_data(saved)
	assert_eq(s.join(recruit, id), "", "taken after a restart")
	assert_eq(reg.get_skill_xp(boss, "Leadership"), _xp("lead"), "a recruit grants who invited them")
	assert_eq(reg.get_skill_xp(recruit, "Leadership"), 0, "and not the recruit")
	assert_true((s.to_data()["clans"][id]["inviters"] as Dictionary).is_empty(), "a used invite keeps no inviter")
	r["root"]._clock.time_days += 1.0
	assert_eq(s.leave(recruit), "", "the recruit leaves")
	s.invite(boss, recruit)
	assert_eq(s.join(recruit, id), "", "and joins again")
	assert_eq(reg.get_skill_xp(boss, "Leadership"), _xp("lead"), "which grants nothing the second time")
	s.invite(boss, r["ids"][2])
	s.join(r["ids"][2], id)
	assert_eq(reg.get_skill_xp(boss, "Leadership"), 2 * _xp("lead"), "another recruit does")
	r["root"]._clock.time_days += float(WorkSkills.limits("lead")["repeatDays"])
	s.leave(recruit)
	s.invite(boss, recruit)
	s.join(recruit, id)
	assert_eq(reg.get_skill_xp(boss, "Leadership"), 3 * _xp("lead"), "the first again once the window is over")
	# A second officer inviting a recruit back is paid nothing either, across a restart too.
	var officer: String = r["ids"][2]
	assert_eq(s.set_role(boss, officer, "elder"), "", "an officer")
	assert_eq(s.leave(recruit), "", "the recruit leaves once more")
	s.from_data(JSON.parse_string(JSON.stringify(s.to_data())))
	assert_eq(s.invite(officer, recruit), "", "the officer invites them")
	assert_eq(s.join(recruit, id), "", "they join")
	assert_eq(reg.get_skill_xp(officer, "Leadership"), 0, "and the officer gains nothing")
	# Inviting again does not take the credit from the first inviter.
	var other := reg.resolve_identity(20, "")
	assert_eq(s.invite(boss, other), "", "the founder invites")
	s.invite(officer, other)
	var before := reg.get_skill_xp(boss, "Leadership")
	r["root"]._clock.time_days += 1.0
	s.join(other, id)
	assert_eq([reg.get_skill_xp(boss, "Leadership"), reg.get_skill_xp(officer, "Leadership")], [before + _xp("lead"), 0], "the first inviter is paid")
	# An inviter who has left the clan since is not paid.
	r["root"]._clock.time_days += float(WorkSkills.limits("lead")["repeatDays"])
	s.leave(recruit)
	s.invite(officer, recruit)
	s.leave(officer)
	s.join(recruit, id)
	assert_eq(reg.get_skill_xp(officer, "Leadership"), 0, "an inviter who left gains nothing")
	s.free()
	_free_rig(r)

func _test_client() -> void:
	var r := _rig()
	r["w"].unwire()
	r["root"]._is_client = true
	r["w"].wire(r["root"])
	assert_eq(r["w"].connection_count(), 0, "a client listens to none of it")
	GameBus.trade_completed.emit({ "parties": r["ids"] })
	assert_eq(r["reg"].get_skill_xp(r["ids"][0], "Trade"), 0, "a trade it is told of grants nothing there")
	_free_rig(r)

func _test_rows() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var skills := { "discover": "Cartography", "voyage": "Navigation", "trade": "Trade", "lead": "Leadership" }
	for kind: String in skills:
		assert_eq(str(WorkSkills.row(kind).get("skill", "")), skills[kind], "%s grows %s" % [kind, skills[kind]])
		assert_true(int(WorkSkills.limits(kind).get("cap", 0)) >= 1, "%s has a cap" % kind)
		assert_true(SkillPage.trainers(skills[kind]).has(kind), "the skill page lists it")
		assert_false(WorkSkills.without_source().has(skills[kind]), "%s has a source now" % skills[kind])
		for loc in ["en", "pt_BR"]:
			assert_true(str((cats[loc] as Dictionary).get("ui.work." + kind, "")).strip_edges() != "", "%s has ui.work.%s" % [loc, kind])
	assert_true(WorkSkills.limits("build").is_empty(), "work that uses something up has no cap")
