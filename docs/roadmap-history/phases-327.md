# Roadmap history — Phase 327

## Phase 327 — The Game options tab fits the screen, and the controls window opens from it (done)

Owner's playtest: Esc > Options > Game makes the screen too big and shows the controls below its buttons. The controls
window (Shift + ?) has a "restart tutorial" button; the owner wants that action only in the options, so the same
information is not in two windows. The controls window also needs a better look.

- The Game tab lays out inside the window size budget of Phase 328, in a scroll container if needed, so every button
  is visible at 1280×720. The controls list is not in this tab.
- The Game tab gains one "Controls" button that opens the existing controls window. Opening it closes the options
  window (Phase 328).
- The controls window loses its "restart tutorial" button. The restart action stays in the Game tab, and nowhere else.
- The controls window is tidied: action and key in two columns, grouped by category, using the same font and spacing as
  the rest of the UI. Its rows are generated from the input map, not typed by hand.
- Labels go through `I18n`.

**Acceptance criteria**
- Suite: at 1280×720 every control of the Game tab is inside its window and the window is inside the viewport; the
  controls list is not a child of the Game tab.
- Suite: the Controls button opens the controls window and closes the options window.
- Suite: the restart-tutorial action is reachable from the Game tab, and the controls window's node tree has no such
  control (source audit).
- Suite: every input-map action has a row in the controls window; a test fails if one is missing.
- Whether the controls window looks better is a visual judgement: filed as a GitHub issue (see the PR).
