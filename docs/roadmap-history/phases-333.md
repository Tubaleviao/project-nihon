# Roadmap history — Phase 333

## Phase 333 — Follow-up burn-down under the debt cap (done)

Filed by autopilot on 2026-12-15: 15 `autopilot-followup` issues were open (cap 10), so Phase 332 could not start.
Every item of six issues is resolved (fixed, or kept with a reason recorded on the issue):

- **#874 (windows, Phase 328):** the phase index is sorted; `WindowStyle.CHROME_H` / `CHROME_W` are derived from named
  `PAD`, `SEPARATION` and `TITLE_BAR_H`, which `_build_window` also uses (test reads the built margins); the one-open audit
  is a whole-file regex that finds exactly one `visible = true` site, inside `open_window`.
- **#849 (fishing):** `FishingRules.catch_of` takes an independent bonus roll for the yield tier; `_kind_along` samples
  every half metre, so a 1 m river is found. The harness slowness is left to the CI perf work (PR #877).
- **#846 (combat aim):** an aim inside the 200 ms window is kept (one slot per peer, dropped on disconnect) and answered
  once the window passes; aim and attack share a host-side line-of-sight check (`CombatWiring.line_clear`, 0.5 m steps
  over column runs); the playtest `fall_to_zero` retries until the bar reads zero (at most 20 rounds).
- **#789 (drawn ground):** `ChunkSurface.ground_at` returns nothing while its worker index is pending (no main-thread
  wait); a second `setup` orphans the pending job and frees the old RIDs, reaped at once and on delete; `DrawnGround`
  guards `index_pending` with `has_method` and `height_at` shares `height_in`; loose-item draw reads continue the next
  frame within the per-frame budget. The rare `edit remesh` flake was not reproduced (kept).
- **#646 and #634:** already fixed on main (#751 forage grant and yield bonus; Phase 267 item names; persisted
  `looseTaken`; refusal keys to the asking peer). The newcomer-ground prime stays on the main thread: cached per seed,
  10–21 ms once per world.

**Acceptance criteria**
- The full suite passes; each fixed item has a registered test named with its issue number.
- At most 10 `autopilot-followup` issues are open when the PR merges.
