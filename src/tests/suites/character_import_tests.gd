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
	_run_test("character import: the ledger survives a save and every refusal key exists in en and pt_BR", _test_save_and_keys)

func _xp_total(r: Dictionary) -> int:
	var t := 0
	for s in r["xp"]:
		t += int(r["xp"][s])
	return t

func _test_policies() -> void:
	var a := HostKey.ephemeral()
	var b := HostKey.ephemeral()
	var p := PlayerKey.ephemeral()
	var d := ProgressDelta.make(a, str(p["fingerprint"]), "c1", { "mining": 120 }, 1)
	assert_eq(ProgressDelta.verify(d), "", "a fresh delta verifies")
	var trusted := CharacterImport.new(str(b["fingerprint"]), "trusted", [str(a["fingerprint"])])
	var r := trusted.evaluate(str(p["fingerprint"]), [d], 500, NOW)
	assert_eq(int(r["xp"].get("mining", 0)), 120, "trusted listing A: the XP arrives")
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
	var bad := ProgressDelta.make(a, pk, "c1", { "mining": 10 }, 1)
	bad["skillXp"] = { "mining": 900 }
	var r: Dictionary = imp.call().evaluate(pk, [bad], 500, NOW)
	assert_eq(_xp_total(r), 0, "a tampered delta adds nothing")
	assert_eq(str(r["refused"][0]["reason"]), ProgressDelta.R_SIGNATURE, "bad signature")
	var for_q := ProgressDelta.make(a, str(q["fingerprint"]), "c1", { "mining": 10 }, 1)
	r = imp.call().evaluate(pk, [for_q], 500, NOW)
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_OTHER_KEY, "a delta issued to another player key")
	var one := ProgressDelta.make(a, pk, "c1", { "mining": 10 }, 7)
	r = imp.call().evaluate(pk, [one, one], 500, NOW)
	assert_eq(_xp_total(r), 10, "a duplicate (issuer, sequence) counts once")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_DUPLICATE, "and is named")
	var fat := ProgressDelta.make(a, pk, "c1", { "mining": 5000 }, 2)
	r = imp.call().evaluate(pk, [fat], 500, NOW)
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_CAP_DELTA, "XP over the per-delta cap")
	var day: RefCounted = imp.call()
	var n := 0
	var applied := 0
	for i in 8:
		applied += int(day.evaluate(pk, [ProgressDelta.make(a, pk, "c1", { "mining": 1000 }, 100 + i)], 500, NOW + i)["applied"])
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
		last = rate.evaluate(pk, [ProgressDelta.make(a, pk, "c1", { "mining": 1 }, 500 + i)], 500, NOW)
	assert_eq(str(last["reason"]), CharacterImport.R_RATE, "imports per key per hour are limited")

func _test_replay_and_own() -> void:
	var a := HostKey.ephemeral()
	var b := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "mining": 50 }, 1)
	var imp := CharacterImport.new(str(b["fingerprint"]), "open")
	assert_eq(_xp_total(imp.evaluate(pk, [d], 500, NOW)), 50, "first join adds the XP")
	assert_eq(_xp_total(imp.evaluate(pk, [d], 500, NOW + 10)), 0, "the same set on the next join adds nothing")
	var own := ProgressDelta.make(b, pk, "c1", { "mining": 50 }, 1)
	var r := imp.evaluate(pk, [own], 500, NOW + 20)
	assert_eq(_xp_total(r), 0, "a delta this host signed adds nothing")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_OWN, "named as its own")

func _test_empty_character() -> void:
	var a := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "mining": 50 }, 1)
	var imp := CharacterImport.new("other", "open")
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	CharacterImport.apply_to(reg, "p1", imp.evaluate(pk, [d], 500, NOW))
	var rec := reg.get_record("p1")
	assert_eq(int(reg.get_skill_xp("p1", "mining")), 50, "the skill XP is there")
	assert_true(not rec.has("clan") or str(rec["clan"]) == "", "no clan")
	assert_true(rec.get("research", {}).is_empty(), "no research")
	reg.free()

func _test_save_and_keys() -> void:
	var a := HostKey.ephemeral()
	var pk := str(PlayerKey.ephemeral()["fingerprint"])
	var d := ProgressDelta.make(a, pk, "c1", { "mining": 50 }, 1)
	var imp := CharacterImport.new("other", "open")
	imp.evaluate(pk, [d], 500, NOW)
	var again := CharacterImport.new("other", "open")
	again.load_save(imp.to_save())
	assert_eq(_xp_total(again.evaluate(pk, [d], 500, NOW + 5)), 0, "the applied pairs are saved")
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	for key in [ProgressDelta.R_MALFORMED, ProgressDelta.R_SIGNATURE, CharacterImport.R_POLICY, CharacterImport.R_COUNT,
			CharacterImport.R_SIZE, CharacterImport.R_RATE, CharacterImport.R_OTHER_KEY, CharacterImport.R_ISSUER,
			CharacterImport.R_OWN, CharacterImport.R_DUPLICATE, CharacterImport.R_CAP_DELTA, CharacterImport.R_CAP_DAY]:
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(key, "")) != "", "%s exists in %s" % [key, loc])
