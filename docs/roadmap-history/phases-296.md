# Roadmap history — Phase 296

## Phase 296 — Work and combat by trait: no more tools in the game

Runtime for Phase 295. Everything that today asks for a `toolType` or `harvestTool` asks the work table instead.

- One rules function, `EquipmentRules.can_do(item, work)` and `work_speed(item, work)`, read from the fabric tables;
  `InventorySlice.find_tool`, `TreeSlice` felling, mining, digging, dissecting (`harvest`), chest lock picking,
  crafting's tool checks, the tutorial's tool tags and `RigTree.attack_clip_for` all call it, and none of them reads
  `toolType` again.
- The held item's traits set its combat damage and damage type on the host; armour reduces by damage type.
- The attack clip comes from the category (Phase 287's chains), not from whether the item is a tool.
- UI: the item tooltip shows the category, the traits and what the item can do (fell, mine, dissect…), all
  localized; the word "tool" is gone from the UI catalog.
- Saves: an item saved before this phase loads as the same equipment.
- Remove the Phase 295 bridge: `items/index.js` stops deriving `toolType`, `harvestTool` and `efficiency`, and
  `WorkTimes.toolSpeeds` gives way to `Equipment.workTraits`; the fabric validators that still read the bridge
  (work times, stone tools, chests, tutorial, harvest) read the work table instead.

**Acceptance criteria**
- A grep test fails on any `toolType` or `harvestTool` read in `src/`.
- Suite: any axe fells a tree; an item with Sharp but not Blunt (heavy) does not (or does at the table's slow speed);
  a pick mines rock; an item with Piercing but no Blunt does not; any knife dissects a creature; a sword does not
  dissect unless it is in the knife category.
- Suite (host): a pick's hit deals less damage than any other category's item of the same tier, and deals blunt and
  piercing damage; armour with blunt protection reduces the blunt share.
- Suite: an inventory saved before this phase loads with every item able to do what it did before.
- Suite: tooltip strings exist in both locales; no UI string contains the word "tool" as a category.
- Playtest bot `tutorial` and `fight` steps pass with the new rules.

Done (2026-11-22). `EquipmentRules` (`src/character/equipment_rules.gd`) reads the fabric's `Equipment` tables:
`spec_of`, `can_do(item, work)`, `work_speed(item, work)` (the same way-matching as the fabric, material raise
included), `works_of`, `harvest_work`, `combat_damage`, `clip_family`, `player_hit`, `creature_hit`, `protection` and
`armour_factor`. `InventorySlice.find_for_work(work)` replaces `find_tool` (the fastest usable held item for a work);
felling, mining and digging (`WorkTime.actions[..].work`, the item's work speed, else bare hands), building
(`Structure.buildWork`, refusal `build_required`), lock picking (`ChestsAndDoors.locks.work`), the chest destruction
method, harvesting (`CarcassRules.tools_of`, `Equipment.harvestWorks`), the tutorial's tags (the equipment category),
the crafting window's `work_gear` tab and `ComboChain.weapon_class` / `RigTree.attack_clip_for` (the category's clip
family; `CombatCombos.twoHandedItems` is gone) all go through it. The Phase 295 bridge is removed: no item carries
`toolType`, `harvestTool` or `efficiency`, `WorkTimes.toolSpeeds` is gone, and the work-time, stone-tool, chest,
tutorial and harvest validators read the items' `works`. On the host a player's hit deals the held item's
`combatDamage` × `Equipment.combatScale` (2.5), empty hands `Equipment.unarmed` (4 blunt; every item hits harder, the
validator checks), a creature's `baseDamage` split by `Equipment.creatureDamageShares`; a hit on a player keeps
Σ share × (1 − protection) of each type, the protection from the registry's worn set (host-validated at equip).
The inventory tooltip shows the category, the traits with their grades and what the item can do (`ui.tip_*`, en and
pt_BR), and the UI catalog no longer calls anything a tool (the suite checks both columns). Suite
`equipment_trait_tests.gd` covers the criteria, including a grep of `src/` for `toolType`/`harvestTool`.
