# Roadmap history — Phase 358

## Phase 358 — Books leave the technology window

Owner's playtest, 2026-12-17: the technology window still lists books and blueprints under the tree (the
books-and-blueprints list built under the tree in `src/ui/ui_windows.gd`, next to the details panel at ~427–442,
fed by `writing_rows()` and `writing_actions()`), though Phase 332 moved writing them to the Writing
Station (`src/ui/writing_window.gd`).

- The technology window shows the tree and the selected technology's details only; the books-and-blueprints list
  and its Write and Read actions are removed from it. Writing stays at the Writing Station; reading a book stays
  where Phase 332 put it.
- The space the list used goes to the tree. Locale keys and code used only by the removed list are deleted.

**Acceptance criteria**
- Suite: the built technology window has no books list and no Write/Read buttons; the Writing Station still lists
  and writes books.
- Locale check: every locale has the same keys; no key left unused.

**Done (2026-12-17).** `_build_technology_content` builds the toolbar, the tree and the details only; the books scroll,
`_technology_box`, `TECH_WRITING_MIN_HEIGHT` and the list loop in `refresh_technology` are gone, and the tree row takes
the room. Write/Read: the Read action stays in the pack (`writing_actions`), Write at the Writing Station. No locale key
was left unused: `ui.writing_header` and `ui.writing_line` are the Writing Station window's own. Checks: `ui` suite
(no `TechWritingScroll`, no Write/Read button, the Writing Station window exists), `tech tree` suite (the tree row
expands), `writing` suite (the station still lists and writes).
