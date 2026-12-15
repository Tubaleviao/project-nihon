# Phase 328 (archived)

## Phase 328 — Windows are opaque, fit the game window, and only one is open at a time

Owner's playtest: most windows are transparent, some are bigger than the game window, and several can be open at once.
The player should see one window at a time: opening a window closes the others.

- Every window uses the opaque window style (alpha 1.0). The translucent variant is removed. The tutorial panel
  (Phase 326) is the only HUD exception, because it is not a window.
- A window's size is clamped to the game viewport minus a margin, at open and on resize. A window whose content is
  taller scrolls instead of growing.
- One window open at a time: every window opens through one function, which closes the others first. Esc closes the
  open window. Closing a window does not reopen others.
- Alerts and toasts (such as a trade request, Phase 331) are not windows, so they never close the window the player is
  using.

**Acceptance criteria**
- Suite: every window's background style has alpha 1.0.
- Suite: at 1024×576, 1280×720 and 1920×1080 each window's rectangle is inside the viewport, and a window with more
  content scrolls.
- Suite: opening window B while window A is open leaves only B open. Source audit: no window is shown except through
  that one open function.
- Suite: a toast raised while a window is open leaves the window open.
- Whether the windows look right is a visual judgement: filed as a GitHub issue.

