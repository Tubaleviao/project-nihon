# Roadmap history — Phase 320

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 320 — The Perf workflow green on main: wan_bad teleport, timing gates and the clan loop ✅ Done

Filed by autopilot on 2026-12-08. The scheduled `perf.yml` run on `main` failed on 5 of its last 6 nights
(2026-12-03 to 2026-12-08): the two-client harness under `wan_bad` (`admin_teleport` reports `no_landing`), the
playtest timing gates (walk, craft and fight p95, flight, mount), once the `wan_br` harness with the native builder,
and once the clan loop (the chest chain `chest_clan` / `chest_move` / `outsider_chest` beats). The PR #800 review
(#801) traced them to main, not to one PR. A red nightly run hides real regressions, so this phase makes it green and
keeps it green; it does not loosen a gate to get there without recording why.

- `admin_teleport` under `wan_bad`: the host gives the client 25 s × the profile scale to report a landing, while the
  client first waits for its home chunk, the teleport packet and the destination chunk. Measure each wait under the
  profile, then make the host's deadline start when the destination chunk is sent (or wait on the client's report
  of each stage), so a slow link is not read as a failed teleport.
- Playtest timing: run the three-run median locally and on the runner with `--playtest-profile`, find the phase
  that grew past budget for each failing step, and fix it, or re-baseline `docs/perf/playtest-budget.json` with a
  line in `docs/perf/playtest-baseline.md` naming the commit that raised it and why.
- Clan loop: find why the smith ends without a chest (no Branch in the pack in the failed runs: likely the loose-item
  changes of Phases 261 and 318) and make the bot's gathering not depend on one loose-item spot.
- `gate-health.yml` (or `perf.yml`) reports which job failed on each nightly run in the job summary, so the next
  regression names itself.

Related: the perf items of #801 (its loose-item items belong to Phase 318, which folds that issue in).

**Acceptance criteria**
- Net harness: an `admin_teleport` test under an emulated `wan_bad` link in the suite or `tools/net_harness.sh`
  lands within 1 m; a suite test pins the host deadline to the destination-chunk send.
- `perf.yml` run by `workflow_dispatch` on this phase's head passes every job three times in a row; the PR links the runs.
- `tools/stress_clan.sh` reaches the `chest_clan`, `chest_move` and `outsider_chest` beats in three runs in a row.
- Every changed budget in `docs/perf/playtest-budget.json` has a line in `playtest-baseline.md`; `check_playtest_budget.py`
  passes.
- The headless suite is green.

**Delivered** in PR #850 (clan bots under the foot cap, the clan chest chain, the `admin_teleport` deadline from
the send with its suite test, the guarded playtest exit, the Perf job summary), PR #851 (native builder reads of
short neighbour maps, the clan pull-back storm, the wan_bad walk race) and PR #852 (the native coarse-build race in
the revisit step, the clan digger's aim at the exposed face with `DIG_MAX` 16, the record flight skipped on the
GDScript builder, debug symbols in the Perf native build). The timing gates came back once the crashes and the clan
storm were fixed: none of these PRs changed `docs/perf/playtest-budget.json` (its last change, #827 on 2026-12-08,
the day the phase was filed, raised craft and fight from 16 to 18 ms and is recorded in the budget table of `playtest-baseline.md`). Every completed `perf.yml` run on `main`
after #852 passed (pushes and the 2026-12-11 nightly). The close-out PR links its three `workflow_dispatch` runs
and three local `tools/stress_clan.sh` runs.

`Gate health` reads the last 40 runs of each job against a 10% failure threshold, so it reports the Perf jobs
until the failures from before #852 leave its window.
