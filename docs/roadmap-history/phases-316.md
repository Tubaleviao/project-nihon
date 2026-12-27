# Roadmap history — Phase 316

## Phase 316 — The crafting window opens with Alt+C

Owner's playtest, 2026-12-06: crafting opens with Alt+H; C is what a player looks for. Alt+C is free
(`window_shortcut_tests.gd` lists C as unused).

- `src/ui/window_shortcuts.gd` `TABLE`: crafting moves from `KEY_H` to `KEY_C`; H is freed.
- Every hint, tooltip and tutorial line that names the crafting shortcut reads it from the table (no literal "H").

**Done.** `WindowShortcuts.TABLE` has crafting on `KEY_C`; H is free. The tutorial's crafting step names the shortcut
(`{2}` in `tutorial.crafting.body`, from `WindowShortcuts.label_of`). Tests: `_test_crafting_alt_c` in
`window_shortcut_tests.gd`.

**Acceptance criteria**
- Suite: Alt+C opens and closes the crafting window; Alt+H opens nothing; the shortcut table has no duplicate key.
- Suite: a source audit finds no hard-coded `Alt+H`/`KEY_H` for crafting; the tutorial's crafting hint shows Alt+C in
  both locales.
