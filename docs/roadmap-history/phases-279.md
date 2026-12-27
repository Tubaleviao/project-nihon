# Roadmap history — Phase 279

## Phase 279 — Pick up with E

Owner's playtest, 2026-11-19: picking up is on T (`PICK_KEY := KEY_T`, `loose_item_slice.gd:26`) and should be on
E, the key most games use. Bare E today toggles all equipment on and off (`player_slice.gd`, "inspect the naked
body"), and both keys are in `Hotbar.RESERVED_KEYS`.

- Picking up moves to E. The equipment toggle moves to T (the freed key). Both stay reserved for hotbar boxes.
- The keys become input-map actions in `project.godot` (`pick_up`, `toggle_equipment`) instead of hard-coded
  key codes, so later rebinding (an options-window task) has something to rebind. The handlers read the action,
  not the keycode, and still ignore Alt+letter window shortcuts and focused text fields (Phase 219).
- Every on-screen hint that names the key (`src/ui/input_labels.gd`, tutorial texts, the help overlay) reads it
  from the action, so no text says "T" for picking up. Locale strings that embed the letter take it as a param.

**Acceptance criteria** (done: `pick_up` / `toggle_equipment` in `project.godot`, `InputLabels.is_bare_action_press` in `src/ui/input_labels.gd`, `src/tests/suites/pick_up_key_tests.gd`)
- [x] Suite: an E press with a pickup in reach emits the pick-up intent; a T press emits the equipment toggle; E in a
  focused text field does neither; Alt+E still opens the inventory and does not pick up.
- [x] Suite: no `KEY_T` or `KEY_E` literal remains in the pick-up or equipment-toggle handlers (a source audit like the
  existing ones); the input labels for `pick_up` and `toggle_equipment` resolve to E and T.
- [x] Playtest bot `tutorial` step passes with E (its `_pick_loose` helper presses `KEY_T` today; it moves to
  the key bound to the `pick_up` action, not a literal).
- [x] Locale check: no new string in one locale only.
