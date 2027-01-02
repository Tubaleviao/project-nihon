# Phase 346 — Rebind every control from the controls window

Filed by autopilot on 2026-12-17. Phase 327 made the controls window a generated two-column list
(`InputLabels.controls_rows()`), and the hotbar (Phase 196) and the gesture wheel (Phase 159) can already take a new key,
but every other action in `project.godot`'s input map is fixed (`input_labels.gd`: "rebindable later from an options
window"). Players on other keyboard layouts (AZERTY, ABNT2) cannot move comfortably.

- `src/ui/input_binds.gd` (pure): the default binds read from `project.godot`'s input map at boot, the player's
  overrides from `user://settings.json` (`input.binds`), the merged map, and a conflict check (a key already bound to
  another action in the same context is refused with a key naming the other action, unless the player confirms a
  swap). Reserved keys (Esc, the hotbar's `RESERVED_KEYS`) cannot be taken. Applying writes through
  `InputMap.action_erase_events` / `action_add_event` once, at boot and on change, so every reader of the input map
  (and `InputLabels.action_keys`) follows without its own code.
- The controls window: each row gets a Change button that waits for the next key or mouse button (Esc cancels), a
  Reset button per row and a Reset all; the Phase 196 hotbar rebind and the gesture key move into the same store so
  there is one place the binds live. Labels that name a key (tutorial, toasts, tooltips) re-render on change.
- Gamepad binds stay as they are (out of scope; stated in the file).

**Acceptance criteria**
- Suite: `input_binds` merges defaults and overrides; a conflicting bind is refused with the other action's key; a
  swap moves both; a reserved key is refused; an override for an action that no longer exists is dropped on load
  without error.
- Suite: after a rebind, `InputLabels.action_keys` and every `controls_rows()` entry for that action name the new key,
  and `is_bare_action_press` answers for the new key and not the old one.
- Suite: binds survive a settings save and load; Reset all restores the `project.godot` defaults; the old hotbar and
  gesture settings keys migrate into `input.binds` once.
- Suite: no new hard-coded strings (the Phase 148 literal audit passes); every new key exists in `en` and `pt_BR`.
- The headless suite is green on both boot paths.

**Built:**
- `src/ui/input_binds.gd` — the one store: 42 actions (movement, world, interface, 13 Alt+letter windows, 9 hotbar boxes),
  defaults from `project.godot`'s input map, overrides under `input.binds`, conflict / swap / reserved rules, one-time
  migration of the gesture key and the hotbar file's box keys.
- `src/ui/controls_panel.gd` — Change / Reset per action, Reset all, swap prompt, under the legend in the controls window.
- Every raw keycode handler now asks the input map (WASD, F, R, B, G, Z, M, N, minimap zoom, window letters, the mouse
  buttons). Fixed on purpose: Esc, Enter, Tab, `/`, `?`, Backspace, 1-9, Shift / Ctrl / Alt chords and the wheel.
- A host message that names a key sends `I18n.ref("bind", action)`, so each client shows its own key.
- Gamepad binds are untouched.
- Tests: `src/tests/suites/input_binds_tests.gd`.
