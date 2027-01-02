# Roadmap history — Phase 404

## Phase 404 — The chest in the tutorial, right after the forge

Owner's playtest, 2026-12-29: the chest is a very important item and the tutorial never mentions it. It goes right after the
forge.

A chest is made by hand from 8 thornwood planks and 1 ferrite ingot (`RecipeChest`, unlocked by Basic Carpentry). The ingot
is smelted at the forge, so the first moment a player can make one is when the forge stands.

**Built (2026-12-31).**

- **Steps** `craft_chest`, `place_chest` and `store_item` in `fabric/gameplay/tutorial.js`, between `place_forge` and `craft_tool`. No
  later step requires them.
- **Trigger `chest_stored`** (no params). `ChestWiring` raises it when the host resolves a `put` as accepted: on the host's own
  bus for its own player, and as one `chest_stored` flag in that peer's own state for a client. Nobody else is told.
- **Facts:** `TutorialWiring.facts_of` lists the items the placed stations were made from (`placed`), and
  `TutorialRules.facts_complete` counts them as crafted. A bench or forge that stands passes its craft step the same way.
- **Gates:** `tutorial_chest_tests.gd`, two new cases in `tools/check_tutorial.js`, the harness step `chest_stored`
  (`net_harness_chest.gd`), and the bot's tutorial step, which crafts, places, opens and fills the chest.
- **Split for the line cap:** the bot's tutorial step moved to `playtest_tutorial.gd`, and the harness's settlement steps to
  `net_harness_settlement.gd`.

## Tasks

- Three steps in the `first_stations` chapter (`fabric/gameplay/tutorial.js`), between `place_forge` and `craft_tool`:
  - `craft_chest`: requires `place_forge` and `mine_stone`; completes on `item_crafted` `Chest`. The card says to smelt ferrite
    ore into an ingot at the forge, then craft the chest from the crafting window with planks and the ingot.
  - `place_chest`: requires `craft_chest`; completes on `station_placed` `chest`.
  - `store_item`: requires `place_chest`; completes when the player puts any item into a chest. The card names the key that
    opens it, says that Shift + click moves a whole stack, and that only the owner can open it unless they change that.
- A trigger kind `chest_stored` for the last step, raised on the player's own deposit once the host has accepted it (never on
  the request), on a listen host and on a client. It goes in `TutorialRules.EVENT_ONLY_KINDS`: no player fact shows a past
  deposit.
- `craft_tool` does not require the chest steps, so a player who skips them is not held.
- Texts in `en` and `pt_BR`. The step count and any test that lists the steps follow.
- Existing players: a chest in the pack passes `craft_chest` silently, and one placed near them passes both `craft_chest` and
  `place_chest`. `facts_complete` (Phase 369) reads `item_crafted` from the pack alone, so it is extended to count a placed
  station as its item crafted. Steps already done stay done.

**Acceptance criteria**

- `npm run validate`, `npm run check-drift` and `node tools/check_tutorial.js` pass; the checker rejects a `chest_stored`
  trigger with a param.
- Suite: the steps come up in the order `place_forge`, `craft_chest`, `place_chest`, `store_item`, `craft_tool`; `craft_tool`
  can be completed with the chest steps open.
- Suite: an accepted deposit completes `store_item`; a refused one and another player's deposit do not.
- Suite: a player with a placed chest near them is not asked to make or place one, one with a chest only in the pack is still
  asked to place it, and a saved tutorial from before this phase loads with its progress.
- Net harness: a client's accepted deposit completes the step on that client.
- Playtest bot: the `tutorial` step makes, places and fills the chest.
- The headless suite is green on both boot paths; every new key exists in both locales.
