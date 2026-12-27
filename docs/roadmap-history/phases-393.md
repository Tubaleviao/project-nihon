# Roadmap history — Phase 393

## Phase 393 — Gates that gate

The CI gates have drifted: the timing gate measures the runner (budgets raised three times in 12 days while green medians rose 1.5–2×); `tools/check_roadmap.js` parses 4-column rows but every table has 3, so it checks nothing (the roadmap contradicts itself on 356–358, and 362 was marked done on a side-branch merge); a cancelled required job counts as green in Gate health; the follow-up cap counts visual checks and the functional Perf scenarios run only with a label. Review of 2026-12-22, issues #961, #962, #963, #964.

- Timing relative to a calibration workload on the same runner; budget raises need a recorded cause.
- `check_roadmap.js` parses the real tables and fails on zero rows; 356–358 fixed; done means merged into `main`.
- A cancelled required job is not green; `fail-fast: false` in the release matrix.
- Visual checks labelled `human-verification`, outside the cap; functional Perf scenarios on every `main` push.

**Acceptance criteria**
- `check_roadmap.js` fails on a seeded contradiction; CI config passes actionlint; Gate health reports a cancelled job as red.

**Done**
- Timing: every bot run times a fixed workload without game code (`src/tests/runner_calibration.gd`, `calibration_ms` in
  the report) and `tools/check_playtest_budget.py` scales the walk and craft budgets by it (fight does not follow the machine). It replaces PR #980's two-speed table.
  The craft budget came back from 24 to 18 ms. The December rise is explained in `docs/perf/playtest-baseline.md`.
- Every budget value has a `history` entry with its cause; `tools/check_budget_history.js` (CI) refuses a change without
  one, or a pull request that rewrites an old entry.
- `check_roadmap.js`: Phase 401 replaced the tables with one spec file per phase, so there are no rows left to parse and
  the 356–358 contradiction went with them. The check fails when the open folder is missing or empty, when the
  history holds no phase, and on a phase both open and done. "Done means merged into `main`" is a standing rule in `docs/roadmap/README.md`.
- `check_gate_health.sh` counts a cancelled or timed-out job as red, with a self-test on canned runs. The macOS job of
  issue #963 no longer exists (PR #977). The release matrix has `fail-fast: false`.
- `check_followups.sh` leaves out issues labelled `human-verification`.
- `perf.yml` ran on `main` already; it now also runs for a change to the budgets in `docs/perf/`, and the clan loop runs
  on every pull request that touches gameplay code, without the `perf` label. A push to `main` that changes only prose
  still runs no scenario.
