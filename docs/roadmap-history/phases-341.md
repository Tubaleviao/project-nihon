# Roadmap history — Phase 341

## Phase 341 — Eating, drinking and cooking: food and potions do something

Filed by autopilot on 2026-12-16. The fabric has food and potions (`FieldRations` and `AlchemyPotion` in
`items/food.js`, the three fish of Phase 322, which are "edible, and good cooked"), Alchemy recipes grant XP for
brewing potions, and Phase 338's crops are to be "edible or cookable through the existing food rules", but no runtime
code eats, drinks or cooks anything: no use intent, no effect, no cooking recipe. A catch or a potion is only weight.

**Done (2026-12-22).** `Consumables` (`fabric/gameplay/consumables.js`, checked by `tools/check_consumables.js` in CI)
gives each edible item its effect, its cooldown and what a spoiled one does. A raw trout, carp or mackerel cooks into
one `CookedFish` (18 health against 4 or 5 raw) at a hearth; the recipes come with Basic Carpentry and the `cooking`
domain trains Alchemy. The host's `ConsumableSlice` checks the rate, the body, the pack and the cooldown, takes one
unit and heals or poisons the body it simulates; a heal over time ends on death and nothing is saved. A player eats with
E when nothing else is in reach and the selected hotbar box holds food, or with Use on the item. A heal at full
health is refused and the food kept. Stacked items carry no per-unit condition yet, so no food in a pack can be
spoiled and no potion broken in play: those rules are in the table and tested, and wait for that condition. The HUD's status line
counts a running effect down. Stamina and void resistance have no runtime system, so those recipes are listed with the
reason; no shipped item has a `regen` effect yet, but the factor is applied to rest. Harness step: `eat_cooked_fish`.

- Fabric: a `consumables` table (`fabric/gameplay/consumables.js`): per edible item its effect (`heal` an amount, or
  `heal_over_time` an amount over seconds, or a `regen` factor on the Phase 159 rest regeneration (`GestureRules.regen_amount`) for a duration), a
  shared cooldown per effect kind (the potions brewed by `RecipeHealthPotion`, `RecipeStaminaPotion` and
  `RecipeVoidResistPotion` included; an effect with no runtime system yet, such as stamina or void resistance, is listed
  in the table with a reason instead of a made-up effect), and what a spoiled or broken item does (refused for food; the poison the
  `AlchemyPotion` rule names, as a damage over time, for a broken potion). Cooking recipes at the hearth station
  (raw fish → cooked fish with a better effect; rations from grass and duskfiber already craftable stay as they are)
  with a `cooking` craft domain mapped to an existing skill row or listed in Phase 340's `SKILLS_WITHOUT_SOURCE` table
  with a reason. Sound events for eat and drink. A validator rule and `tools/check_consumables.js` (in CI) reject an
  edible item with no effect, an effect on a non-edible item, a zero duration and a cooking recipe whose station is
  not a hearth.
- Runtime: `src/inventory/consumable_rules.gd` (pure: the effect of one use from the fabric row, the item's condition
  and the cooldown state) and a host `use_item_intent` (hotbar: the selected item's use key; inventory: a Use entry on
  right click): the host checks the item is in the user's pack, edible, not on cooldown, rate-limited like every
  intent, consumes one unit with `consume_items`, applies the effect to its own health record and syncs health; the
  client shows a toast from a key. An effect over time ends on death and is not saved across a restart (stated in the
  rules).
- The fight HUD shows an active effect's remaining time (key + locale-formatted seconds).

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_consumables.js` rejects its four bad tables in CI.
- Suite: `consumable_rules` gives each fabric row's effect; a spoiled food is refused with its key; a broken potion
  applies the poison; a second use inside the cooldown is refused.
- Suite (host): a use intent for an item not in the pack, a non-edible item, over the rate limit or from a dead
  character is refused with a reason key and consumes nothing; an accepted one removes exactly one unit and raises
  health by the fabric amount (capped at the maximum); a heal over time ends on death.
- Suite (host): cooking a raw fish at a hearth gives the cooked fish; away from a hearth it is refused with the
  Phase 332 station refusal pattern.
- Net harness step: a hurt client eats a cooked fish and its synced health rises; a second bite inside the cooldown is
  refused.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.
