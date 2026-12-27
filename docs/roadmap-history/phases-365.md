# Roadmap history — Phase 365

## Phase 365 — The chest window: the inventory beside it, items moved by drag and drop

Owner's request, 2026-12-18: the chest window is not useful. Opening a chest opens the inventory beside it, and items
move by dragging between them, as dropping on the ground does (a small quantity window for a stack of more than one),
instead of typing the item's name and a count.

- Using a chest opens its window and the inventory beside it, side by side and inside the game window (the one
  exception to Phase 328's one window at a time). Closing the chest closes the inventory it opened; an inventory the
  player had open already stays. A door's window (no items) opens no inventory.
- The chest's stacks are slots (icon and count). An inventory slot dropped on the chest window puts it in; a chest
  slot dropped on the inventory takes it out. One item, or a whole stack with Shift, moves at once; a bigger stack
  opens the quantity dialog (Phase 264), titled for putting in or taking out. The host's checks are unchanged
  (`ChestSlice.put` / `take`).
- Fast transfer (owner's request, 2026-12-19): with a chest open, Shift+click on an inventory stack puts the whole
  stack in at once, with no quantity dialog. A worn slot, a plain click or a door's window moves nothing.

**Acceptance criteria**
- Suite (`chest_window_tests.gd`): the pair opens and closes together, side by side inside the viewport; a door opens
  none; the panel has no text field and one slot per stack; put and take send one intent at once for one item or
  Shift, and the dialog's chosen amount otherwise; each side refuses its own kind; the dialog's title and button name
  the move in every locale; Shift+click on an inventory stack sends one put of its full count only while a chest that
  holds items is open.
- The look is a visual check (owner playtest).

**Done (2026-12-18).** `chest_panel.gd` (slots, drag source and drop target), `UiSheetHud.chest_accepts_drop` /
`drop_on_chest` / `inventory_accepts_drop` / `drop_on_inventory` / `chest_transfer` / `quick_put`, companion windows in
`ui_windows.gd` (`COMPANIONS`), the shared quantity dialog's `purpose`. The typed item and count fields are gone.
