extends "res://src/tests/test_support.gd"
## Phase 341 — eating and drinking: the pure rules over the fabric's `Consumables` table.

const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("consumables: each edible item's use gives its fabric row's effect", _test_effects)
	_run_test("consumables: spoiled food, a cooldown and a thing that is no food are refused with a key; a broken potion poisons", _test_refusals)
	_run_test("consumables: an effect over time adds up to its amount however it is sliced", _test_over_time)

func _table() -> Dictionary:
	return GameData.WORLD_SYSTEMS["Consumables"].get("effects")

func _test_effects() -> void:
	assert_true(_table().size() >= 5, "rations, a potion and the fish")
	for item in _table():
		var row: Dictionary = _table()[item]
		assert_true(GameData.ITEMS.has(item) and ConsumableRules.is_edible(item), "%s is an item and edible" % item)
		var got := ConsumableRules.use(item, false, {}, 0.0)
		assert_eq([got["reason"], got["use"], got["effect"]], ["", row["use"], row["effect"]], "%s does what its row says" % item)
		assert_true(ConsumableRules.cooldown_of(str(got["cooldown_kind"])) > 0.0, "%s starts a cooldown" % item)

func _test_refusals() -> void:
	assert_eq(ConsumableRules.use("Forge", false, {}, 0.0)["reason"], ConsumableRules.REASON_NOT_EDIBLE, "a forge is no food")
	assert_eq(ConsumableRules.use("FieldRations", true, {}, 0.0)["reason"], ConsumableRules.REASON_SPOILED, "spoiled rations")
	var bad := ConsumableRules.use("AlchemyPotion", true, {}, 0.0)
	assert_eq([bad["reason"], bad["effect"]["kind"]], ["", "poison"], "a broken potion is drunk, and poisons")
	assert_true(ConsumableRules.health_between(bad["effect"], 0.0, 999.0) < 0.0, "which costs health")
	var ready := { "heal": 15.0 }
	assert_eq(ConsumableRules.use("RiverTrout", false, ready, 14.9)["reason"], ConsumableRules.REASON_COOLDOWN, "a second bite too soon")
	assert_eq(ConsumableRules.use("AlchemyPotion", true, ready, 14.9)["reason"], ConsumableRules.REASON_COOLDOWN, "the clock is the kind's, whatever the item")
	assert_eq(ConsumableRules.use("RiverTrout", false, ready, 15.0)["reason"], "", "and works again on time")
	assert_eq(ConsumableRules.use("FieldRations", false, ready, 0.0)["reason"], "", "another kind has its own clock")
	var catalog: Dictionary = I18n.parse_csv(I18n.CATALOG_PATH)["catalog"]
	for key in [ConsumableRules.REASON_NOT_EDIBLE, ConsumableRules.REASON_SPOILED, ConsumableRules.REASON_COOLDOWN]:
		for loc in ["en", "pt_BR"]:
			assert_true(str((catalog[loc] as Dictionary).get(key, "")) != "", "%s in %s" % [key, loc])

func _test_over_time() -> void:
	var hot := { "kind": "heal_over_time", "amount": 20.0, "seconds": 20.0 }
	var sum := 0.0
	var at := 0.0
	while at < 30.0:
		sum += ConsumableRules.health_between(hot, at, at + 0.7)
		at += 0.7
	assert_true(absf(sum - 20.0) < 0.0001, "20 health over 20 s in 0.7 s steps (%f)" % sum)
	assert_eq(ConsumableRules.health_between({ "kind": "heal", "amount": 5.0 }, 0.0, 0.0), 5.0, "a heal is all at once")
	assert_eq(ConsumableRules.health_between({ "kind": "heal", "amount": 5.0 }, 0.1, 9.0), 0.0, "and only once")
	var regen := { "kind": "regen", "factor": 3.0, "seconds": 10.0 }
	assert_eq([ConsumableRules.regen_factor(regen, 9.9), ConsumableRules.regen_factor(regen, 10.0), ConsumableRules.regen_factor(hot, 1.0)], [3.0, 1.0, 1.0],
		"a regen factor lasts its seconds")
	assert_eq([ConsumableRules.remaining(hot, 5.0), ConsumableRules.remaining(hot, 25.0)], [15.0, 0.0], "the seconds left")
