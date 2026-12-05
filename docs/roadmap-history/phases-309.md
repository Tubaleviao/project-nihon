## Phase 309 — The hotbar equips: the selected item is in the hand and the only one that works

Extends Phase 280 (the held mesh) and corrects Phase 296, whose spec has work read the held item: the code still
searches the whole pack.

Owner's playtest, 2026-11-29: the hotbar should work as a quick-equip bar. The selected tool or weapon should be in
the character's hand, and an axe anywhere in the pack fells trees at axe speed. Phase 280 attaches the held mesh
(`HeldItem.set_held`, `src/character/held_item.gd` ~50–100), and combat reads the held item (`GearTiers.wielded`,
`src/character/gear_tiers.gd` ~87–94). Work does not: `WorkTime.held_tool` (`src/core/work_time.gd` ~92–96) calls
`inventory.find_for_work` (`src/inventory/inventory_slice.gd` ~339–350), the fastest unbroken tool in the whole pack,
for felling, mining and digging (`work_host.gd` ~87, `voxel_dig.gd` ~145, `voxel_shape.gd` ~103).

- Work reads the held item only: the selected hotbar item, else the equipped main hand, else bare hands. The host
  uses the held item id it already checks and syncs (Phase 280), never a search of the inventory. Felling, mining,
  digging, dissecting, lock picking and every other `workTraits` job (Phase 296) follow the same rule.
- Durability is taken from the held item only.
- The held item is seen in the hand for every equipment category (knife, sword, axe, pick, shovel, hammer…): any
  held item that does not show is fixed, with the grip from the model (Phase 280).
- A tutorial or hint that says "you need an axe" says "hold an axe" (localized), and the work bar's speed label
  names the held item.

**Done** (PR for Phase 309).

**Acceptance criteria**
- Suite (host): with a stone axe in the pack and an empty hand, felling runs at bare-hands speed (or is refused where
  bare hands cannot); with the axe selected, at axe speed. The same for a pick on rock and a shovel on soil.
- Suite (host): durability is taken from the held item, never from another item in the pack.
- Suite: no caller of `find_for_work` remains in the work paths (a source audit).
- Suite: every equipment category's placeholder model attaches under `socket_weapon_r` when held.
- Playtest `mine`, `gather` and `tutorial` steps select the tool before working and pass.
