# Roadmap history — Phase 291

## Phase 291 — Right-click look puts the cursor back where it was

Owner's playtest with a second player, 2026-11-20 (Phase 251): every right click moves the mouse pointer up and to
the left. Cause: `PlayerSlice._begin_look` stores `get_viewport().get_mouse_position()`, which is in the root
viewport's coordinates, and `_end_look` hands it to `Input.warp_mouse`, which takes window pixels. With
`window/stretch/mode="canvas_items"` the two differ by the stretch scale whenever the window is larger than the
base size, so the pointer lands closer to the top-left corner on every release, by more the larger the window.

- Store and restore the pointer in one coordinate space: read the window position (`DisplayServer.mouse_get_position`
  minus the window position, or `get_window().get_mouse_position()`) and warp to it, or convert the stored viewport
  position through the root viewport's final transform before warping. One helper does the conversion; nothing else
  calls `warp_mouse` with a viewport position.
- The same fix covers every other `warp_mouse` call (grep finds them), and the cursor is not moved at all when the
  look ends because the window lost focus.
- A right click that never becomes a look (pressed and released with no motion) leaves the pointer exactly where it
  was.

**Done.** `src/player/pointer.gd` is the only `warp_mouse` caller: it converts the stored viewport position through
the viewport's final transform and does not warp when the window lost focus. The suite checks the round trip at
scales 1.0/1.5/2.0 through `_begin_look`/`_end_look` on a stretched SubViewport (the stored position is set directly, since an unparented viewport has no pointer), ten looks without
drift and a grep for stray `warp_mouse` calls.

**Acceptance criteria**
- Suite: with a stretch scale of 1.0, 1.5 and 2.0 (window size set against the base size), `_begin_look` then
  `_end_look` restores a pointer stored at (100, 100), the window centre and the bottom-right corner to within 1 px
  of where it started.
- Suite: ten looks in a row leave the pointer where it started (no drift).
- `tools/check_*.js` (or a suite grep test) rejects a `warp_mouse` call outside the helper.
