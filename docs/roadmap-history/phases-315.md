# Roadmap history — Phase 315

## Phase 315 — Tools go in the hand slot

Owner's playtest, 2026-12-06: dragging a pick onto the hand slot of the Character window does not equip it. The drop
check (`src/ui/ui_sheet_hud.gd` `slot_accepts_drop` ~321) requires `EquipmentRules.slot_of(id) == slot`, which reads
the item's `equipmentSlot`; since Phase 295 only `veilsteellongsword` has one (`MainHand`), so picks, axes, shovels and
every other hand item are refused. A drag from the hotbar (`kind == "hotbar"`) is always refused.

- The fabric derives each item's slot from its `equipmentCategory` (hand categories — tools, weapons — go to
  `MainHand`, shields to `OffHand`, …), so no hand item lacks a slot; the validator rejects an equipment category with
  no slot. Fabric PR first, then the runtime PR.
- The hand slot accepts a drop from the bag and from the hotbar. Equipping through the hand slot and selecting the item
  in the hotbar are the same act: the item becomes the held item (Phase 314's host state), and the hotbar selection
  moves to its box if it has one.
- A refused drop shows why (`equip.refused.<reason>`, both locales) instead of doing nothing.

**Done (fabric: PR #825; runtime: this PR).** `EquipmentRules.slot_of` falls back to the item's category slot
(`Equipment.categories[..].slot`), `CharacterSlice._equipment_def` reads it, so every hand item equips in `MainHand`
(shields `OffHand`). The hand slot takes a drop from the bag and from the hotbar (`UiSheetHud.slot_receives`);
a drop that does not fit is refused with `equip.refused.<not_item|not_equipment|wrong_slot|not_in_bag|no_character>`
(toast, both locales). Equipping into a hand slot emits `held_item_intent` and moves the hotbar selection to the
item's box, so it is the same act as selecting it. Tests: `p315:` in `ui_tests.gd`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `tools/check_equipment.js` (or the existing equipment checker) proves the
  validator rejects a hand category with no slot.
- Suite: every item with a hand `equipmentCategory` has `slot_of == "MainHand"`.
- Suite: dropping a stone pick from the bag and from the hotbar onto the hand slot equips it, and
  `held_for_work("mine")` returns it on host and client.
- Suite: dropping a chest armour on the hand slot is refused with a localized reason; locale check passes.
