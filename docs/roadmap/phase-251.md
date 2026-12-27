# Phase 251 — A human playtest: what would make the game fun

The owner plays the game, as a new player would, to find what keeps it from being fun. Per the rule
in [README.md](README.md) this is not an automated criterion: it is tracked as a GitHub issue, and its
findings come back as new phases.

- Before the session: a release build from Phase 248 on the fabric world of Phase 238, a fresh
  character, and a checklist in the issue (first hour, gathering and crafting, building, combat,
  travel, playing with a friend, performance, anything confusing or dull).
- After: each finding becomes a GitHub issue (bug, polish or feature), and the ones worth a phase
  each get a spec file in this folder with automated acceptance criteria.

**Acceptance criteria**
- A GitHub issue for the playtest exists with the checklist, and this phase records its number.
- The phase is done when the issue is closed and every finding is filed as an issue or a new phase.
- Revised 2026-11-12: the playtest repeats. After every five feature phases closed since the last
  one, a new issue is opened from the same checklist and this phase's number is reused; a phase that
  starts while such an issue is overdue is noted in its PR.
- Revised 2026-11-13: this phase is a standing checkpoint and is never closed. Each session's issue
  is closed when its findings are filed; the phase itself stays in the priority order, where the
  owner places it.

Open human checks to cover in a session: #133 (frame times and seams on a 20-chunk walk), #134 (walk, mine and build
10,000 km from the origin) and #674 (does the chibi placeholder rig look good).

**Sessions**
- 2026-11-06: four bugs and three menus, filed as Phases 219–226.
- 2026-11-13: the first hour and the character, filed as Phases 259–266 (top of the priority
  order). Findings: the character starts with a tunic and an axe instead of nothing; there is no
  gentle area to start in; tools need a bench and bare hands cannot chop; gathering is one click
  with no sense of how long it takes; a dig takes a visible while to change the ground; a drop of a
  stack has no way to choose how many; the character is ugly and not the chibi style the owner
  wants; the creation screen does not show the chosen hair style; the Character window shows a
  different body from the one walking in the world.
- 2026-11-20: the first session with a second player, filed as Phases 291–296 (after 287 in the priority
  order). Findings: other players are drawn as shapes, not people; other players and creatures jump instead of
  walking; a right click moves the pointer up-left; the market shows the seller's id. The owner also dropped
  the tool concept for equipment categories and traits.
- 2026-11-29: filed as Phases 304–313 (after 247 in the priority order). Findings: rock-like streaks on far grass
  from the level of detail; trees, branches and rocks floating; the camera going under the ground in a dug hole; no
  creature HP or damage shown in a fight; stations on U and no prompt for what is interactive; a new world starting
  at night; creatures appearing late and out of nothing; work using any tool in the pack instead of the held one;
  no durability in the hotbar or details on right click; the same skill shown several times in the skill window.
