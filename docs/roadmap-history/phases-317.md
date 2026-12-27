# Roadmap history — Phase 317

## Phase 317 — A focused window owns the input (done)

Built: `UiSlice.focused_window` / `focus_window` / `clear_window_focus`, `PlayerSlice.window_focus_hold` (read by `world_input_allowed()` and `keys_live()`), `UiSlice.window_primary_action`, the title bar's `focused` meta and gold title, `src/tests/suites/window_focus_tests.gd`, and the `craft` playtest step crafting with Space.

Owner's playtest, 2026-12-06: with a window open, Space still jumps, the mouse wheel zooms the camera, E interacts with
the world, and so on. The only gate on world input is `PlayerSlice.world_input_allowed()` (`src/player/player_slice.gd`
~345: frozen, creation, pause, `TextFocus.is_typing()`); `UiSlice.any_window_open()` is read only by Esc and close-all.
Jump is polled (~371, fly ~1034), the wheel zoom is in `_unhandled_input` (~493), E at ~538.

- A window focus model: opening a window or clicking inside one focuses it; clicking the world, right-click look or
  closing the window returns focus to the world. The focused window is drawn as such (title bar highlight).
- While a window has focus, world input is off: movement, jump, fly, wheel zoom, E/interact, hotbar digits, attack and
  work. `world_input_allowed()` gains the window-focus check, and every world input (polled or event) goes through
  it. Esc and the Alt+letter window shortcuts still work.
- Space is the window's primary action: a window may declare one (crafting: craft the selected recipe through
  `craft_selected()`; others later); Space with no primary action does nothing. Buttons that keep focus must not make
  Space press them twice (the craft button gets `FOCUS_NONE` or the primary action consumes the event).
- The wheel scrolls the focused window's list if it has one, and never zooms the camera.

**Acceptance criteria**
- Suite: with the crafting window focused, Space crafts the selected recipe once and the player does not jump; wheel
  does not change the camera distance; E emits no interact intent; WASD does not move.
- Suite: after clicking the world (or closing the window), Space jumps and the wheel zooms again.
- Suite: a source audit: every world-input read in `player_slice.gd` and `interact_input.gd` is behind
  `world_input_allowed()`.
- Suite: opening a window or clicking inside it sets it as the focused window and clicking the world clears it; the
  focused window's title bar carries the highlight style flag (the look itself is checked by the `craft` step's
  screenshot, not by a human).
- Playtest `craft` step crafts with Space in the focused window.
