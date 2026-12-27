# Phase 393 — Gates that gate

The CI gates have drifted: the timing gate measures the runner (budgets raised three times in 12 days while green medians rose 1.5–2×); `tools/check_roadmap.js` parses 4-column rows but every table has 3, so it checks nothing (the roadmap contradicts itself on 356–358, and 362 was marked done on a side-branch merge); a cancelled required job counts as green in Gate health; the follow-up cap counts visual checks and the functional Perf scenarios run only with a label. Review of 2026-12-22, issues #961, #962, #963, #964.

- Timing relative to a calibration workload on the same runner; budget raises need a recorded cause.
- `check_roadmap.js` parses the real tables and fails on zero rows; 356–358 fixed; done means merged into `main`.
- A cancelled required job is not green; `fail-fast: false` in the release matrix.
- Visual checks labelled `human-verification`, outside the cap; functional Perf scenarios on every `main` push.

**Acceptance criteria**
- `check_roadmap.js` fails on a seeded contradiction; CI config passes actionlint; Gate health reports a cancelled job as red.
