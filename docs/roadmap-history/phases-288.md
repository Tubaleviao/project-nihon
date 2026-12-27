# Roadmap history — Phase 288

## Phase 288 — Recipe cards you can read: a real icon area in the crafting window

Owner's playtest, 2026-11-19: the crafting window does not show the items to craft properly; the part with the
item icons is too thin. In `src/ui/craft_window.gd` the card grid sits in a `ScrollContainer` with
`SIZE_EXPAND_FILL` and no minimum height, sharing the window's height with the search field, the tabs and the
detail panel below, so the detail takes the space and the grid shrinks to a strip. Each card is a 92×76 `Button`
with `expand_icon`, so the icon gets what is left of 76 px after the text line (11 px font) and shrinks further
when the name wraps.

- The card grid gets a minimum height of at least two full card rows, and the window's minimum size grows to fit
  it; the detail panel scrolls on its own instead of squeezing the grid.
- A card is a fixed layout, not a `Button` icon: a square icon area of at least 56×56 px (`TextureRect`,
  `STRETCH_KEEP_ASPECT_CENTERED`), the name under it on up to two lines with ellipsis, and the count badge in a
  corner. The selected card has a visible border; a card that cannot be crafted is dimmed but its icon stays
  readable. Applies to the hand window and the station windows (Phase 269), which share the class.
- The column count follows the window width (cards keep their size; a wider window shows more columns), so a
  resized window never squeezes the icons.
- The detail panel's input icons grow from 24 to 32 px.
- No new user-facing strings, or every new one is in both locales.

**Acceptance criteria** (done: `src/ui/craft_window.gd`, `src/tests/suites/crafting_window_tests.gd`, the bot's `craft` step)
- [x] Suite: a hand window built with the default size has a grid area at least two card rows tall; every card's
  icon rect is at least 56×56 px and square; with a long localized name the icon rect keeps its size; the
  column count is the most cards (with the grid's separation) that fit the grid's width, at three window widths.
- [x] Suite: a station window (Phase 269) gets the same card layout; the detail panel's input icons are 32 px.
- [x] Playtest bot `craft` step screenshot is taken with the window open and the step checks the card icon sizes.
