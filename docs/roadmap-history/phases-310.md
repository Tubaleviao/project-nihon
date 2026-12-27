# Roadmap history — Phase 310

## Phase 310 — Durability in the hotbar, and an item's details on right click

Owner's playtest, 2026-11-29: the player should see durability in the hotbar, and an item's details on right click
in the inventory. Durability exists per instance (`get_durability`, `src/inventory/inventory_slice.gd` ~356); the
inventory shows it in the hover tooltip (`src/ui/ui_windows.gd` ~31–34, `src/ui/item_tooltip.gd`), as a tint on worn
items (`src/ui/ui_slice.gd` ~854) and as `[cur/max]` in the text list. The hotbar shows nothing, and right click in
the inventory opens an actions menu (`src/ui/ui_slice.gd` ~870–886) with no details.

- Each hotbar slot holding an item with durability draws a thin bar along its bottom, coloured by the share left
  (green, yellow, red) and hidden at full; a broken item shows a broken mark. The bar follows the instance the slot
  will hold (the one Phase 309 equips).
- Right click on an inventory item opens a details panel next to it: name, icon, category and traits (Phase 296),
  damage, what it can do, durability as a number and a bar, weight and stack count. The actions (drop, split,
  equip…) stay in the same panel, under the details.
- All labels are catalog keys in both locales; numbers are formatted for the locale.

**Acceptance criteria**
- Suite: a hotbar slot with a damaged item has a durability bar whose fill is the share left; a full or
  durability-less item has none; the bar updates when the held item loses durability.
- Suite: right click on an inventory item opens the details panel with its name, durability, traits and actions; the
  panel closes on Esc or a click outside.
- Locale check: every new key is in `en` and `pt_BR`.

**Implemented** (hotbar bar in `src/ui/hotbar.gd`, details popup in `src/ui/item_details_panel.gd`, tests in
`src/tests/suites/item_details_tests.gd`): each box draws a thin bar (green above half, yellow above a quarter,
red below, a full red bar and a ✖ when broken) from `Hotbar.durability_provider`, hidden at full and for items
without durability; it redraws on every `inventory_changed`. Until Phase 309 lands the bar follows the inventory's
worst instance of the item, which is the one that will be equipped. Right click on an inventory item opens
`ItemDetailsPanel` (a `PopupPanel`, closed by Esc or a click outside): name, icon, category, traits, damage,
what it can do, durability as a number and a bar, weight, count, and the action buttons under them. New keys
`ui.detail_*` in both locales.
