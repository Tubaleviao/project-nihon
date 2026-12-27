# Roadmap history — Phase 355

## Phase 355 — Every tutorial step that opens a window names its shortcut

**Done.** Steps list `window:<key>` in `inputs`; `TutorialCard.keys_for` reads the key from `WindowShortcuts`; audits in `tutorial_tests.gd`.

Owner's playtest, 2026-12-17: tutorial steps that ask the player to open a window, the inventory among them, do not
say which key opens it.

- Every tutorial step whose goal is opening a window (or using one) shows the window's shortcut, read from the
  input map through `src/ui/input_labels.gd` as a param of the step's text (never a letter written into a locale
  string), so a later rebind (Phase 346) changes the text too.
- The fabric step table (`GameData.TUTORIALS["Tutorial"]`, read by `src/tutorial/tutorial_rules.gd`; steps already
  carry `inputs`) lists the window's action in the step's `inputs`, and the card (`src/tutorial/tutorial_card.gd`)
  renders the key from it, so a new step gets the shortcut without new code.

**Acceptance criteria**
- Suite: for every tutorial step whose trigger is opening a window, the step's `inputs` hold that window's action
  and the rendered text contains its label in `en` and `pt-BR`; a step that opens a window without it fails an audit.
- Suite: no tutorial locale string contains a hard-coded key letter for a window shortcut (an audit like Phase 279's).
- Locale check: every locale has the same keys.
