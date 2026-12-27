# Roadmap history — Phase 401

## Phase 401 — The roadmap on a board, one spec file per phase, and a tidy root

Every phase PR edits the same lines of `ROADMAP.md` (the archived-phases line, the priority table), so every merge puts
the other open PRs in conflict. On 2026-12-23, 23 of 26 open PRs conflicted there, 11 of them in no other file. The
root also holds documents that do not need to be there. Owner's request, 2026-12-23.

**Starts when** no phase PR is open: each one edits `ROADMAP.md`, so a restructure before that makes their conflicts
worse. While this phase is first in the list, no other new phase starts; open PRs are reviewed, merged or closed.

**The board**
- The GitHub project "Development" (number 2) holds order and status: one short issue per open, parked or deferred
  phase, titled `Phase <N>: <title>` and linking its spec file. Board position is the priority order, top first.
  Done phases are not imported.
- A phase PR says `Closes #<issue>`, and the board's workflow moves a closed issue to Done.
- Board status is not a lock: `claim take` is still required before starting a phase.

**The specs**
- Each open, parked or deferred phase gets one file, `docs/roadmap/phase-<N>.md`: goal, tasks, acceptance criteria. A
  phase PR edits only its own file. No file in the repository lists the order or status of phases.
- Specs stay in the repository so they are reviewed in PRs and versioned with the code. Agents take instructions from
  the spec file, never from issue comments, which anyone may be able to write.
- `docs/roadmap/README.md` replaces `ROADMAP.md`: the introduction, the standing rules (human verification, follow-up
  debt cap) and a link to the board. The arc introductions and "why this order" notes move to `docs/roadmap-history/`,
  which stays where it is.

**The root**
- Move to `docs/`: `characters.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` and `SECURITY.md` (GitHub also finds the
  last three there).
- Stay at the root: `README.md`, `LICENSE`, `THIRD_PARTY.md` (the notices kept beside the licence), `CHANGELOG.md` (read
  by the release tooling), and `CLAUDE.md` and `AGENTS.md` (agents look for them there).
- Update every reference: the path filters in `ci.yml` and `perf.yml`, `tools/check_front_door.sh`, the
  `res://characters.md` test in `creation_tests.gd`, comments and fabric text (then regenerate), and links in documents.

**The tools**
- `tools/check_roadmap.js` checks the spec files instead of the index: file name matches heading, acceptance criteria
  present, no duplicate phase number across open specs and history, no status table.
- `claude-autopilot` (its own repository, its own PR, merged together with this one): picks the next phase from the
  board and reads its spec file; replaces the `ROADMAP.md` hash that releases a parked project with one over the board
  order and the spec files; skips the run when the GitHub API does not answer, rather than guessing an order; drops
  the roadmap rule from `conflicts.py`; and updates its prompts.
- `CLAUDE.md` and `CONTRIBUTING.md` describe the new workflow.

**Acceptance criteria**
- `node tools/check_roadmap.js` passes on the spec files and rejects a fixture for each rule above.
- A CI check fails when `ROADMAP.md` exists at the root, or when a Markdown file outside the list above is added there.
- A CI check finds no broken relative link in the tracked Markdown files outside `bible/` and `wiki/`.
- A script compares the board with `docs/roadmap/` and passes: every spec has exactly one open issue on the board, and
  every open phase issue has a spec.
- Two branches that each finish a different phase merge into `main` in either order without a conflict (a scripted test
  in a temporary repository).
- `check_front_door.sh --self-test`, `npm run validate`, `npm run check-drift` and the full suite pass.
- `claude-autopilot`'s tests cover choosing the next phase from a recorded board response, and the API failure case.

**As built (2026-12-27)**
- 19 specs in `docs/roadmap/`: 15 open, 3 parked (231, 233, 246) and 339, deferred, whose spec came back from git history.
  Deferred work with no phase number is in `docs/roadmap/ideas.md`.
- 98 specs of finished phases that were still in `ROADMAP.md` moved to `docs/roadmap-history/`. The arc introductions are in
  `arcs.md` and the "why this order" notes in `order-notes.md`, without their status columns and the priority table.
- Phase issues carry the label `phase`, because other open issues are also titled "Phase N: ...". Only the owner's count.
- `tools/check_roadmap.js` checks the specs, `tools/check_docs.js` the root and the links, `tools/check_roadmap_merge.sh` the
  two-branch merge; CI runs them. `tools/roadmap_board.js` compares the board with the specs and, with `--sync`, opens
  missing issues. CI runs only its self-test: the workflow token cannot read a user's project.
