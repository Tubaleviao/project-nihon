extends "res://src/tests/test_support.gd"
## Phase 230 — progress deltas signed by a host and the import policy that decides which a world adds.

const HostKey := preload("res://src/networking/host_key.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const ProgressDelta := preload("res://src/networking/progress_delta.gd")
const CharacterImport := preload("res://src/networking/character_import.gd")
const I18n := preload("res://src/core/i18n.gd")

const NOW := 1800000000

func register() -> void:
	_run_test("character import: a trusted host adds a listed issuer's delta, local ignores, unlisted is ignored", _test_policies)
	_run_test("character import: bad signature, other key, duplicate, caps, size and count are refused without a change", _test_refusals)
	_run_test("character import: a replay on a second join and the host's own delta add nothing", _test_replay_and_own)
	_run_test("character import: an imported character has no inventory, research or clan", _test_empty_character)
	_run_test("character import: a client's XP travels A to B and back to A", _test_world_trip)
	_run_test("character import: the client keeps only verified deltas for its own key", _test_delta_store)
	_run_test("character import: the ledger survives a save and every refusal key exists in en and pt_BR", _test_save_and_keys)
	_run_test("character import: a full ledger refuses a new key and never forgets an old one (#866)", _test_ledger_full)
	_run_test("character import: the client store caps characters and keeps only the assigned one (#866)", _test_store_bounds)
	_run_test("character import: XP imported on B travels on to C with B's (#866)", _test_chain_a_b_c)
	_run_test("character import: the ledger is a watermark per issuer and character, in any presented order (#866)", _test_watermark)
	_run_test("character import: one issuer's flood never pushes out or crowds out another's deltas (#866)", _test_store_flood)

func _xp_total(r: Dictionary) -> int:
	var t := 0
	for s in r["xp"]:
		t += int(r["xp"][s])
	return t

func _test_policies() -> void:
	var a := HostKey.ephemeral()
	var b := HostKey.ephemeral()
	var p := PlayerKey.ephemeral()
	var d := ProgressDelta.make(a, str(p["fingerprint"]), "c1", { "Mining": 120 }, 1)
	assert_eq(ProgressDelta.verify(d), "", "a fresh delta verifies")
	var trusted := CharacterImport.new(str(b["fingerprint"]), "trusted", [str(a["fingerprint"])])
	var r := trusted.evaluate(str(p["fingerprint"]), [d], 500, NOW)
	assert_eq(int(r["xp"].get("Mining", 0)), 120, "trusted listing A: the XP arrives")
	var local := CharacterImport.new(str(b["fingerprint"]), "local")
	r = local.evaluate(str(p["fingerprint"]), [d], 500, NOW)
	assert_eq(_xp_total(r), 0, "local: a fresh character")
	var other := CharacterImport.new(str(b["fingerprint"]), "trusted", [str(b["fingerprint"])])
	r = other.evaluate(str(p["fingerprint"]), [d], 500, NOW)
	assert_eq(_xp_total(r), 0, "trusted not listing A: ignored")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_ISSUER, "with the issuer reason")
	var open := CharacterImport.new(str(b["fingerprint"]), "open")
	assert_eq(_xp_total(open.evaluate(str(p["fingerprint"]), [d], 500, NOW)), 120, "open takes any signed issuer")

func _test_refusals() -> void:
	var a := HostKey.ephemeral()
	var b := HostKey.ephemeral()
	var p := PlayerKey.ephemeral()
	var q := PlayerKey.ephemeral()
	var pk := str(p["fingerprint"])
	var imp := func() -> RefCounted: return CharacterImport.new(str(b["fingerprint"]), "open")
	var bad := ProgressDelta.make(a, pk, "c1", { "Mining": 10 }, 1)
	bad["skillXp"] = { "Mining": 900 }
	var r: Dictionary = imp.call().evaluate(pk, [bad], 500, NOW)
	assert_eq(_xp_total(r), 0, "a tampered delta adds nothing")
	assert_eq(str(r["refused"][0]["reason"]), ProgressDelta.R_SIGNATURE, "bad signature")
	var for_q := ProgressDelta.make(a, str(q["fingerprint"]), "c1", { "Mining": 10 }, 1)
	r = imp.call().evaluate(pk, [for_q], 500, NOW)
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_OTHER_KEY, "a delta issued to another player key")
	var one := ProgressDelta.make(a, pk, "c1", { "Mining": 10 }, 7)
	r = imp.call().evaluate(pk, [one, one], 500, NOW)
	assert_eq(_xp_total(r), 10, "a duplicate (issuer, sequence) counts once")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_DUPLICATE, "and is named")
	var fat := ProgressDelta.make(a, pk, "c1", { "Mining": 5000 }, 2)
	r = imp.call().evaluate(pk, [fat], 500, NOW)
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_CAP_DELTA, "XP over the per-delta cap")
	var day: RefCounted = imp.call()
	var n := 0
	var applied := 0
	for i in 8:
		applied += int(day.evaluate(pk, [ProgressDelta.make(a, pk, "c1", { "Mining": 1000 }, 100 + i)], 500, NOW + i)["applied"])
	assert_eq(applied, 5, "XP over the per-day cap stops at 5000")
	var many: Array = []
	for i in int(CharacterImport.default_bounds()["maxDeltas"]) + 1:
		many.append(one)
	r = imp.call().evaluate(pk, many, 500, NOW)
	assert_eq(str(r["reason"]), CharacterImport.R_COUNT, "too many deltas")
	assert_eq(_xp_total(r), 0, "refused whole")
	r = imp.call().evaluate(pk, [one], int(CharacterImport.default_bounds()["maxFileBytes"]) + 1, NOW)
	assert_eq(str(r["reason"]), CharacterImport.R_SIZE, "too many bytes")
	var rate: RefCounted = imp.call()
	var last := {}
	for i in int(CharacterImport.default_bounds()["importsPerKeyPerHour"]) + 1:
		last = rate.evaluate(pk, [ProgressDelta.make(a, pk, "c1", { "Mining": 1 }, 500 + i)], 500, NOW)
	assert_eq(str(last["reason"]), CharacterImport.R_RATE, "imports per key per hour are limited")

func _test_replay_and_own() -> void:
	var a := HostKey.ephemeral()
	var b := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "Mining": 50 }, 1)
	var imp := CharacterImport.new(str(b["fingerprint"]), "open")
	assert_eq(_xp_total(imp.evaluate(pk, [d], 500, NOW)), 50, "first join adds the XP")
	assert_eq(_xp_total(imp.evaluate(pk, [d], 500, NOW + 10)), 0, "the same set on the next join adds nothing")
	var own := ProgressDelta.make(b, pk, "c1", { "Mining": 50 }, 1)
	var r := imp.evaluate(pk, [own], 500, NOW + 20)
	assert_eq(_xp_total(r), 0, "a delta this host signed adds nothing")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_OWN, "named as its own")

func _test_empty_character() -> void:
	var a := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "Mining": 50 }, 1)
	var imp := CharacterImport.new("other", "open")
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	CharacterImport.apply_to(reg, "p1", imp.evaluate(pk, [d], 500, NOW))
	var rec := reg.get_record("p1")
	assert_eq(int(reg.get_skill_xp("p1", "Mining")), 50, "the skill XP is there")
	assert_true(not rec.has("clan") or str(rec["clan"]) == "", "no clan")
	assert_true(rec.get("research", {}).is_empty(), "no research")
	reg.free()

func _test_save_and_keys() -> void:
	var a := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "Mining": 50 }, 1)
	var imp := CharacterImport.new("other", "open")
	imp.evaluate(pk, [d], 500, NOW)
	var again := CharacterImport.new("other", "open")
	again.load_save(imp.to_save())
	assert_eq(_xp_total(again.evaluate(pk, [d], 500, NOW + 5)), 0, "the applied pairs are saved")
	# the daily cap survives a JSON round trip (numbers come back as floats)
	var capped := CharacterImport.new("other", "open")
	capped.evaluate(pk, [d], 500, NOW)
	var reloaded := CharacterImport.new("other", "open")
	reloaded.load_save(JSON.parse_string(JSON.stringify(capped.to_save())))
	assert_eq(int(reloaded.to_save()["daily"][pk]["xp"]), 50, "the day's imported XP is restored from JSON")
	# only the game's own skills are imported
	var junk := ProgressDelta.make(a, pk, "c1", { "zzz1": 5 }, 2)
	assert_eq(int(CharacterImport.new("other", "open").evaluate(pk, [junk], 500, NOW)["applied"]), 0, "an unknown skill is refused")
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	for key in [ProgressDelta.R_MALFORMED, ProgressDelta.R_SIGNATURE, CharacterImport.R_POLICY, CharacterImport.R_COUNT,
			CharacterImport.R_SIZE, CharacterImport.R_RATE, CharacterImport.R_OTHER_KEY, CharacterImport.R_ISSUER,
			CharacterImport.R_OWN, CharacterImport.R_DUPLICATE, CharacterImport.R_CAP_DELTA, CharacterImport.R_CAP_DAY,
			CharacterImport.R_FULL]:
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(key, "")) != "", "%s exists in %s" % [key, loc])

# ── Phase 230: the host service and the client's store ────────────────────

const PortabilityHost := preload("res://src/networking/portability_host.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")
const STORE_DIR := "user://test_delta_store_230/"

func _reg_with(pid: String, xp: Dictionary) -> PlayerRegistry:
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	for s in xp:
		reg.add_skill_xp(pid, str(s), int(xp[s]))
	return reg

func _test_world_trip() -> void:
	# A client plays on A, gains XP, joins B (trusted with A), then goes back to A (trusted with B).
	var ka := HostKey.ephemeral()
	var kb := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var host_a := PortabilityHost.new(ka, "trusted", [str(kb["fingerprint"])], "")
	var host_b := PortabilityHost.new(kb, "trusted", [str(ka["fingerprint"])], "")
	var reg_a := _reg_with("pa", {})
	host_a.on_joined(reg_a, 1, "pa", fp)
	reg_a.add_skill_xp("pa", "Mining", 300)
	var d1 := host_a.issue(reg_a, "pa", fp)
	assert_eq(int(d1["skillXp"]["Mining"]), 300, "A issues the XP gained on A")
	assert_true(host_a.issue(reg_a, "pa", fp).is_empty(), "nothing new, nothing issued")
	var reg_b := _reg_with("pb", {})
	host_b.note_presented(2, [d1], 600)
	host_b.on_joined(reg_b, 2, "pb", fp)
	assert_eq(reg_b.get_skill_xp("pb", "Mining"), 300, "B has the XP from A")
	assert_true(host_b.issue(reg_b, "pb", fp).is_empty(), "B does not issue the XP it imported")
	reg_b.add_skill_xp("pb", "Mining", 40)
	var d2 := host_b.issue(reg_b, "pb", fp)
	assert_eq(int(d2["skillXp"]["Mining"]), 40, "B issues only what was earned on B")
	host_a.note_presented(3, [d1, d2], 1200)
	var reg_a2 := reg_a
	host_a.on_joined(reg_a2, 3, "pa", fp)
	assert_eq(reg_a2.get_skill_xp("pa", "Mining"), 340, "back on A: its own delta adds nothing, B's 40 arrives")
	reg_a.free()
	reg_b.free()

func _test_delta_store() -> void:
	DirAccess.make_dir_recursive_absolute(STORE_DIR)
	var a := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, fp, "player_1_2_abcd", { "Mining": 5 }, 1)
	assert_true(DeltaStore.store(d, fp, STORE_DIR, "player_1_2_abcd"), "a verified delta for our key is kept")
	assert_true(DeltaStore.store(d, fp, STORE_DIR), "a repeat is fine")
	assert_eq(DeltaStore.load_for("player_1_2_abcd", STORE_DIR).size(), 1, "and kept once")
	assert_false(DeltaStore.store(d, "other", STORE_DIR), "a delta for another key is refused")
	var forged := d.duplicate(true)
	forged["skillXp"] = { "Mining": 999 }
	assert_false(DeltaStore.store(forged, fp, STORE_DIR), "a forged delta is refused")
	assert_eq(DeltaStore.to_present(fp, STORE_DIR).size(), 1, "the last character's deltas are presented")
	assert_eq(DeltaStore.to_present("other", STORE_DIR).size(), 0, "never another key's")
	for f in ["current.json", "player_1_2_abcd/deltas.json"]:
		DirAccess.remove_absolute(STORE_DIR.path_join(f))
	DirAccess.remove_absolute(STORE_DIR.path_join("player_1_2_abcd"))
	DirAccess.remove_absolute(STORE_DIR)

func _test_ledger_full() -> void:
	var a := HostKey.ephemeral()
	var imp := CharacterImport.new("other", "open")
	var first := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, first, "c1", { "Mining": 10 }, 1)
	assert_eq(int(imp.evaluate(first, [d], 500, NOW)["applied"]), 1, "the first key imports")
	# Fill the ledger with other keys (an entry needs nothing applied to be faked here: only the count matters).
	for i in CharacterImport.MAX_LEDGER_KEYS - 1:
		imp._applied["k%d" % i] = { "x|c": 1 }
	var late := str(PlayerKey.ephemeral()["fingerprint"])
	var r := imp.evaluate(late, [ProgressDelta.make(a, late, "c2", { "Mining": 10 }, 1)], 500, NOW)
	assert_eq(str(r["reason"]), CharacterImport.R_FULL, "a new key past the cap is refused whole")
	assert_eq(_xp_total(r), 0, "and adds nothing")
	assert_true(imp._applied.has(first), "the first key's ledger is still there")
	assert_eq(_xp_total(imp.evaluate(first, [d], 500, NOW + 10)), 0, "so its delta does not apply again")
	var empty := CharacterImport.new("other", "open")
	var nobody := str(PlayerKey.ephemeral()["fingerprint"])
	empty.evaluate(nobody, [ProgressDelta.make(a, "someone_else", "c3", { "Mining": 10 }, 1)], 500, NOW)
	assert_false(empty._applied.has(nobody), "a key that applied nothing takes no ledger slot")

func _rm_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_rm_tree(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)

func _test_store_bounds() -> void:
	var root := "user://test_delta_store_866/"
	_rm_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	var a := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var mine := ProgressDelta.make(a, fp, "mine", { "Mining": 5 }, 1)
	assert_false(DeltaStore.store(ProgressDelta.make(a, fp, "other", { "Mining": 5 }, 2), fp, root, "mine"),
			"a delta for a character the host did not assign us is refused")
	assert_false(DirAccess.dir_exists_absolute(root.path_join("other")), "and makes no directory")
	assert_true(DeltaStore.store(mine, fp, root, "mine"), "the assigned character's delta is kept")
	assert_eq(DeltaStore.to_present(fp, root).size(), 1, "and it is the current character")
	assert_true(DeltaStore.store(ProgressDelta.make(a, fp, "side", { "Mining": 5 }, 3), fp, root), "a delta stored without a known character")
	assert_eq(str(DeltaStore.to_present(fp, root)[0]["characterId"]), "mine", "does not move current.json")
	for i in DeltaStore.MAX_CHARACTERS:
		DirAccess.make_dir_recursive_absolute(root.path_join("c%d" % i))
	assert_false(DeltaStore.store(ProgressDelta.make(a, fp, "late", { "Mining": 5 }, 4), fp, root, "late"),
			"a new character past the cap is refused")
	assert_false(DirAccess.dir_exists_absolute(root.path_join("late")), "with no directory made")
	assert_true(DeltaStore.store(ProgressDelta.make(a, fp, "mine", { "Mining": 5 }, 5), fp, root, "mine"),
			"a known character still keeps its deltas")
	_rm_tree(root)

func _test_chain_a_b_c() -> void:
	var root := "user://test_delta_chain_866/"
	_rm_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	var ka := HostKey.ephemeral()
	var kb := HostKey.ephemeral()
	var kc := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var host_a := PortabilityHost.new(ka, "local", [], "")
	var host_b := PortabilityHost.new(kb, "trusted", [str(ka["fingerprint"])], "")
	var host_c := PortabilityHost.new(kc, "open", [], "")
	# A: earn 300, the client keeps A's delta.
	assert_true(DeltaStore.to_present(fp, root).is_empty(), "nothing to present before any world")
	var reg_a := _reg_with("pa", {})
	host_a.on_joined(reg_a, 1, "pa", fp)
	reg_a.add_skill_xp("pa", "Mining", 300)
	assert_true(DeltaStore.store(host_a.issue(reg_a, "pa", fp), fp, root, "pa"), "A's delta is kept")
	# B: the join presents A's delta, B imports it, the player earns 40 more.
	var to_b := DeltaStore.to_present(fp, root)
	var reg_b := _reg_with("pb", {})
	host_b.note_presented(2, to_b, 600)
	host_b.on_joined(reg_b, 2, "pb", fp)
	reg_b.add_skill_xp("pb", "Mining", 40)
	assert_true(DeltaStore.store(host_b.issue(reg_b, "pb", fp), fp, root, "pb"), "B's delta is kept")
	assert_eq(DeltaStore.origins_of("pb", root), ["pa"], "B's character records that it came from A's")
	# C: the join presents B's delta and A's, so C has both.
	var to_c := DeltaStore.to_present(fp, root)
	assert_eq(to_c.size(), 2, "B's delta and A's are presented")
	var reg_c := _reg_with("pc", {})
	host_c.note_presented(3, to_c, 1200)
	host_c.on_joined(reg_c, 3, "pc", fp)
	assert_eq(reg_c.get_skill_xp("pc", "Mining"), 340, "C has A's 300 and B's 40, none twice")
	# Back on B: A's delta is a duplicate there and B's is its own, so nothing is added.
	host_b.note_presented(4, DeltaStore.to_present(fp, root, "pb"), 1200)
	host_b.on_joined(reg_b, 4, "pb", fp)
	assert_eq(reg_b.get_skill_xp("pb", "Mining"), 340, "a cycle back adds nothing")
	reg_a.free()
	reg_b.free()
	reg_c.free()
	_rm_tree(root)

func _test_watermark() -> void:
	var a := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	# One issuer numbers a key's deltas across its characters: x gets 0..2, y gets 3.
	var x := [ProgressDelta.make(a, pk, "x", { "Mining": 10 }, 0), ProgressDelta.make(a, pk, "x", { "Mining": 10 }, 1),
			ProgressDelta.make(a, pk, "x", { "Mining": 10 }, 2)]
	var y := ProgressDelta.make(a, pk, "y", { "Mining": 7 }, 3)
	var imp := CharacterImport.new("other", "open")
	assert_eq(_xp_total(imp.evaluate(pk, [y], 500, NOW)), 7, "y's delta applies")
	var r := imp.evaluate(pk, [x[2], x[0], x[1]], 500, NOW + 1)
	assert_eq(_xp_total(r), 30, "x's lower sequences still apply after y's, in any presented order")
	assert_eq(_xp_total(imp.evaluate(pk, x + [y], 500, NOW + 2)), 0, "and none of them twice")
	# The daily cap stops a source at its first refusal, so the watermark never jumps over an unapplied delta.
	var cap := int(CharacterImport.default_bounds()["maxXpPerKeyPerDay"])
	var per := int(CharacterImport.default_bounds()["maxXpPerDelta"])
	var big: Array = []
	for i in cap / per + 2:
		big.append(ProgressDelta.make(a, pk, "z", { "Mining": per }, 10 + i))
	var day := CharacterImport.new("other", "open")
	var first := day.evaluate(pk, big, 500, NOW)
	var applied := int(first["applied"])
	assert_true(applied < big.size(), "the day's cap stops the import")
	var next := day.evaluate(pk, big, 500, NOW + 86400)
	assert_eq(int(next["applied"]), mini(big.size() - applied, cap / per), "the next day the rest applies, none lost")
	# A save from before #866 (exact pairs) loads as a mark for every character of that issuer.
	var old := CharacterImport.new("other", "open")
	old.load_save({ "applied": { pk: { "%s#%d" % [str(a["fingerprint"]), 1]: true } }, "daily": {} })
	assert_eq(int(old.evaluate(pk, x, 500, NOW)["applied"]), 2, "an old save's exact pair refuses only what it named")
	var sources := CharacterImport.new("other", "open")
	var many: Array = []
	for i in CharacterImport.MAX_SOURCES + 1:
		many.append(ProgressDelta.make(a, pk, "ch%d" % i, { "Mining": 1 }, i))
	assert_eq(int(sources.evaluate(pk, many, 500, NOW)["applied"]), CharacterImport.MAX_SOURCES, "sources per key are capped")

func _test_store_flood() -> void:
	var root := "user://test_delta_flood_866/"
	_rm_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	var real := HostKey.ephemeral()
	var junk := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	DeltaStore._presented_from = ""
	for i in 3:
		assert_true(DeltaStore.store(ProgressDelta.make(real, fp, "c", { "Mining": 5 }, i), fp, root, "c"), "a real delta")
	# Fill the file to the cap with the flood (signing 512 deltas is slow; the store reads back only the form),
	# then one more stored for real makes the store evict.
	var template := ProgressDelta.make(junk, fp, "c", { "Mining": 1 }, 0)
	var list := DeltaStore.load_for("c", root)
	for i in DeltaStore.MAX_KEPT - list.size():
		var d := template.duplicate(true)
		d["sequence"] = 1000 + i
		list.append(d)
	var f := FileAccess.open(root.path_join("c").path_join(DeltaStore.FILE), FileAccess.WRITE)
	f.store_string(JSON.stringify(list))
	f.close()
	assert_true(DeltaStore.store(ProgressDelta.make(junk, fp, "c", { "Mining": 1 }, 5000), fp, root, "c"), "one more from the flood")
	var kept := DeltaStore.load_for("c", root)
	assert_eq(kept.size(), DeltaStore.MAX_KEPT, "the store stays bounded")
	assert_eq(kept.filter(func(d): return d["issuerKey"] == real["fingerprint"]).size(), 3, "the real host's deltas all stay")
	var shown := DeltaStore.to_present(fp, root)
	assert_eq(shown.filter(func(d): return d["issuerKey"] == real["fingerprint"]).size(), 3, "and are presented beside the flood")
	var reals := shown.filter(func(d): return d["issuerKey"] == real["fingerprint"])
	assert_eq(int(reals[0]["sequence"]), 2, "newest first")
	assert_eq(int(shown[0]["sequence"]), 5000, "the newest of all leads")
	# A fresh issuer key per delta: refused past MAX_ISSUERS, so the real host's deltas stay presented.
	var refused := 0
	for i in 8:
		if not DeltaStore.store(ProgressDelta.make(HostKey.ephemeral(), fp, "c", { "Mining": 1 }, i), fp, root, "c"):
			refused += 1
	assert_eq(refused, 8 - (DeltaStore.MAX_ISSUERS - 2), "issuers past the cap are refused")
	var again := DeltaStore.to_present(fp, root)
	assert_eq(again.filter(func(d): return d["issuerKey"] == real["fingerprint"]).size(), 3, "the real deltas are still presented")
	_rm_tree(root)
