# Playtest frame budget (Phase 174)

`--playtest-bot` records, per step, the frame time split into **process**, **physics** and **render**
and writes the rendering adapter, driver and whether the native chunk builder loaded
(`native_builder`) into `playtest/report.json`:

- **process**: the scene tree's `_process` work of the frame, timed from the first `_process`
  callback (the bot's, at the lowest `process_priority`) to the last (its `FrameEnd` child, at the
  highest). Timers, tweens and deferred calls flushed after the last node are not in it.
- **physics**: the `_physics_process` work of the physics ticks that ran before that frame, bracketed
  the same way (0 when no tick ran).
- **render**: the root viewport's measured render time, CPU + GPU.

`Performance.TIME_PROCESS` is not used: Godot publishes the **maximum** process time of the last
second, once a second (`main/main.cpp`, `process_max`), so a per-frame sample of it is the worst frame
of the last second. Before this was found, the gate read walk at 205 ms (local) and 309 / 473 ms (CI)
"p95 process", above the 93 ms p95 wall frame, and it failed CI on noise.

The gate is the **p95 process time**, not the wall frame time: CI renders with llvmpipe (software), which
inflates the frame but not the process time. The source of truth is `docs/perf/playtest-budget.json`;
the table below mirrors it (a suite test checks they agree).

- The bot exits 1 when a step's p95 process time is over `budget × 1.25`, for walk and craft also `×` the machine's scale (below).
- CI runs the bot 3 times with `--playtest-no-budget` and `tools/check_playtest_budget.py` gates the
  **median** of the three p95s against the same limit, so one noisy run on a shared runner
  does not fail an unrelated PR. It also fails when `native_builder` is not `true`.
- Fixture: an injected 40 ms step fails the gate (`_test_playtest_budget_gate`).

## Budget table

Target for every step: p95 process time ≤ 16 ms. The gate is the budget × 1.25, for walk and craft also × the runner's scale (below).

| Step | Budget p95 process (ms) | Target (ms) | Measured, normal runners (ms) | Measured, slow runners (ms) |
|---|---|---|---|---|
| walk | 18 | 16 | 12.2–21.5 | 22.4–26.3 |
| craft | 18 | 16 | 9.9–16.7 | 20.7–25.5 |
| fight | 23 | 16 | 10.2–27.3 | 13.9–21.2 |

"Measured" is the lowest and highest 3-run median of the 36 Perf runs on `main` from 2026-12-22 (after PR #980) to
2026-12-27 (GitHub runner, llvmpipe, native builder loaded), on the pinned `PlaytestBot.WORLD_SEED` and
`PlaytestBot.PLAYER_ID`: 26 on normal runners, 10 on slow ones, told apart by the record flight's worker time per
crossing (84–106 ms against 125–144 ms, nothing between).

### A budget changes only with a cause (Phase 393)

`history` in the budget file has an entry for every value each number has had: the date, the new value and the cause.
CI's `tools/check_budget_history.js` fails when a number differs from its last entry, when an entry has no cause, and,
on a pull request, when an entry already on its base was changed. Taking a budget or a scaled step out needs an entry
with `"to": null`, and a new `calibration.version` needs a new `calibration.reference_ms` entry after it. "The runner was slow" is no longer a cause: the scale
takes care of that. Before raising a budget, find what the step does more of (`--playtest-profile`).

### The runner's scale (Phase 393)

GitHub hands out several CPU models under one label. Every bot run times a fixed workload that runs no game code
(`src/tests/runner_calibration.gd`: script-shaped work on dictionaries, vectors and a sort; the fastest of 12 rounds,
taken at the start and the end of the run) and writes it to the report as `calibration_ms`, with the CPU's name as `calibration_cpu`. The gate multiplies the
budgets of the steps in `calibration.steps` (walk and craft) by the median of the three runs' times over `calibration.reference_ms`, clamped between `min_scale`
(1.0) and `max_scale` (1.6). A report without the time, or made by another version of the workload, fails the gate.

| Runner CPU | Workload alone (ms) | In the bot (ms) | Scale |
|---|---|---|---|
| reference | 3.6 | | 1.00 |
| EPYC 9V45 | 3.2, one machine 4.0 | 3.2–3.3 | 1.00 |
| Xeon 6975P-C | | 3.4 (again on 2026-12-31) | 1.00 |
| EPYC 9V74 | 3.5–3.6 | 4.8–5.1 on one machine, 2026-12-31 | 1.00 alone, 1.37 on that machine |
| Xeon 8573C | 4.5 | 4.6–4.9 | 1.28–1.36 |
| EPYC 7763 | 4.8–5.0 | 5.1–5.3 | 1.42–1.47 |
| Xeon 8370C | | 5.1–5.2 | 1.42–1.43 |

Those are 16 jobs that ran the workload alone and 10 that ran the bot's `create` step twice, all on 2026-12-27. One
machine's measurements usually differ by 1–3%.
The CPU's name does not give its speed: that EPYC 9V74 (PR #1077, `perf.yml`, three runs) was as slow as an EPYC 7763, with
walk at 24.8 ms and craft at 21.9 ms, and passed because the scale follows the reading, not the name. One slow machine
cannot tell what the bot adds to the workload, so `reference_ms` stays at 3.6. Both playtest jobs now also print the workload
alone (`CALIBRATION_ALONE`, tools/calibration_alone.gd) before the bot, so one job's log has both readings of one machine.
On slow runners walk and craft read about 1.5 times the normal runners' median and the full-detail worker time 1.4
times, so the scale follows the machine. It is not clamped below 1 on a fast runner, because fight's worst frames are
no shorter there. The fight budget is not scaled at all: slow runners read it at 13.9–21.2 ms, inside the normal
runners' range, so a scale would only hide a regression. The flight gates are ratios inside one run and are not scaled; the edit-to-visible
limit is what a player should see, so it is not scaled either.

This replaces the two-speed table (PR #980), which told runners apart by the full-detail chunk build: a change that slowed
that build would have passed as a slow runner.

### Why the medians rose in December 2026 (Phase 393, issue #961)

The same commit reads differently by machine: `f618196c` read walk 13.7 and craft 11.0 ms on one runner and 26.3 and
25.5 ms on another two hours later; `cd172cc3` read walk 18.1 and craft 23.5, then 23.8 and 43.3. The walk "rise" from
9–13 to 17–19 ms is within what one commit shows on different machines, and there is no
step at any one commit in the 59 runs from 2026-12-18 on. Craft was higher: about 19–25 ms on normal runners until
2026-12-21 and 10–17 ms from 2026-12-22 on, so its budget came back from 24 to 18 ms. Fight is a different case: it reads
either 10–15 or 20–28 ms on normal runners, also on one commit (`6cc19a31`: 11.4 and 28.3). The step is about 40
frames long, so its p95 is its second-worst frame; a `--playtest-profile` run (2026-12-22, local: 20.3 ms p95) put
12.8 ms of the worst frames in `creature_ai`. The runs before 2026-12-18 were not looked at.

### Earlier measurements

The same spawn on the commit before Phase 183 measured
locally
walk 59.8 / 41.3 / 42.6, craft 19.8 / 20.7 / 20.5, fight 12.2 / 11.6 / 12.2.

Phase 174's numbers (walk 27.3 CI / 25.6 local, craft 22.6 / 27.1, fight 7.5 / 18.0, budgets 40 / 45 / 35)
were taken on a spawn that changed every run: see "Process time (Phase 183)" below.

p95 wall frame time on Phase 174's runs (2026-10-24, llvmpipe): walk 95 ms, craft 120 ms, fight 104 ms. It is recorded
here and not gated: process is now about a quarter of the wall frame, so most of the frame is
rendering (software) and engine work outside the scene tree's callbacks.

A local run needs a current native library: when `native/src` is newer than `native/bin`, the bot runs
the GDScript fallback (the log says `native version N is older than M; rebuild native/`) and its
numbers are not comparable. Rebuild with `scons platform=linux target=template_debug` in `native/`.

## Flight: main thread per attached chunk (Phase 189)

The `flight` step records the chunk manager's main-thread time (TickProbe `chunks` and the `chunk_*` phases
nested in it) per chunk attached after the warm-up, in `flight.main_ms_per_attach`. It flies a second time
over the same ground with the near ring off (the Phase 187 behaviour: collision and contents on every
attach) and records that as `flight.record_ms_per_attach`. Both flights also record the phases the near
ring removes, collision bodies and contents (`chunk_attach_collision` + `chunk_contents`), as
`flight.near_ms_per_attach` and `flight.record_near_ms_per_attach`, plus every chunk phase per attached
chunk (`phases_ms_per_attach`, `record_phases_ms_per_attach`). `tools/check_playtest_budget.py` fails when
the median near-ring cost over the three CI runs is above half the median of the record's. The whole pump
is report-only: mesh upload and dispatch are not the near ring's to cut, and their share varies by machine
(a 2-core llvmpipe runner pays ~4 ms more per chunk on both flights). The record is measured in the same
run, so the gate holds on any machine.

## Flight: worker ms per crossing (Phase 190)

Each flight also records the worker time of every build reaped after the warm-up
(`ChunkManager.worker_usec`, timed inside the task) per local chunk crossing, as
`flight.worker_ms_per_crossing` and, for the record flight (near ring off, so every chunk is built at full
detail: the Phase 189 load), `flight.record_worker_ms_per_crossing`. `tools/check_playtest_budget.py` fails
when the median over the three CI runs is above a third of the record's median. Local run (native, 3 runs,
seed pinned): 10.8 ms against 116.7 ms (0.09). The stream is dispatch-bound at 90 m/s (about 4.5 builds
per crossing on both flights), so the ratio is close to a coarse build's cost over a full one's: about
1–2 ms (heightmap 0.6 ms) against 24 ms.

## Mine: edit to visible (Phase 263)

The `mine` step holds work for the timed block and at least four more beside it, as a player digs, and records
`edit_visible` from the `EditRemesh` samples of each edited chunk: frames and ms from the dig's completion to the
chunk's mesh attached, split into queue wait, build and the main-thread job, and how many were built ahead while the
work ran (`prebuilt`). `docs/perf/playtest-budget.json` gates the median ms under `edit_visible` (`mine`: 2 frames at
60 Hz, 33.3 ms; PR #648 review: time, not frames counted, because a main-thread build attaches in the frame it was
asked for however long that frame is); the bot and `tools/check_playtest_budget.py` (median of three runs) both fail
over it. The p95 is printed, not gated: since the stone shovel (Phase 300) one hold could make the pit, so the "p95" was a
single edit, and on 2026-12-22 main failed on two runner stalls (60.0 and 56.4 ms for a prebuilt attach that took 10.4 ms in the
run between them). The step now makes at least five edits, and a slow remesh slows all of them.
Local runs (native, 2026-11-17): before PR #648's review fixes, 1 frame p95 but 50–70 ms, because the
edited chunk was built on the main thread in the frame of the dig. After them, the dug chunk is built on a worker while
the work runs and attached as is (6 of 6 digs). The rendered runs (xvfb, opengl3) measured 5.1, 4.8 and 6.4 ms p95,
and the headless run 5.2 ms.

## Process time (Phase 183)

`--playtest-profile` (diagnostic, never the gated run) times every script `_process` of the scene tree by
taking the callbacks over (`src/tests/process_profiler.gd`), with the `TickProbe` phases nested in them
(`creature_ai`, `creature_ai:path_search`, `chunks`, `chunk_attach_*`, `distant_fills`, and a `tick:<module>` phase per wiring module), and
writes per step the mean ms of each phase over all frames and over the worst 5% of frames (the frames that
make the p95).

**The spawn was not pinned.** The world seed was, but the spawn search (`SpawnFinder.find_new`) is seeded by
the player id, and a fresh save minted a new one every run: the bot started on another continent each time,
with 0 to 280 creatures around the gated steps. That was most of the run-to-run spread Phase 174 saw (fight
"varies about 2×"). The bot now pins its id (`PlaytestBot.PLAYER_ID`, a fresh world only, via
`PersistenceWiring.fixed_local_id`); the one chosen starts among ~200 creatures, so creature cost stays in the
gate instead of being dodged by an empty spawn.

Top main-thread cost per step, before → after (profiled means over the worst 5% of frames):

| Step | Top cost before | What it was | Fix |
|---|---|---|---|
| walk | `creature_ai` ~8–10 ms, then `chunk_attach_collision` ~9 ms a chunk and `creature_ai:path_search` spikes up to ~20 ms | every creature of the window ran its full AI every frame; a chunk's collision body made Jolt build an ~11,000-triangle mesh on the main thread; chasers aimed A* at a player beyond the 24-tile search window and spent the whole 600-expansion cap | far idle creatures tick once every `FAR_STRIDE` frames; collision split in quadrants attached one per pump step two rings out; searches aim at the window edge, take the straight line when it is walkable, and are capped in time |
| craft | `creature_ai` ~8 ms, `distant_fills` up to ~5 ms | the AI as above; up to three fill patches (`DistantTerrain.set_unbuilt`) built in one frame | as above; fill patches under a 1 ms per-frame budget |
| fight | `creature_ai` ~9–10 ms | the AI as above | as above |

The fixes, in `src/creature/creature_ai.gd` and `creature_path.gd` unless named:
- **AI level of detail.** An idle (patrolling) wild creature farther than `far_range()` (1.5 × the largest
  fabric `alertRadius` + 16 m) from every player cannot change state, so it ticks once every
  `FAR_STRIDE` (4) frames, round robin, with the time it missed. A near, alerted, chasing, fleeing or
  tamed creature ticks every frame.
- **Path searches.** A time budget per tick (`PATH_BUDGET_USEC`, after the first search) on top of the
  count budget; the straight line first (it is an octile-shortest path, so A* runs only when it is
  blocked); a goal past the search radius is aimed at the window edge on the line to it, and the
  creature plans the next stretch on arrival instead of waiting out a retry; idle searches cap at
  `PATROL_MAX_EXPANSIONS`; every search stops at `PATH_MAX_USEC`; column heights come from a shared
  cache dropped on any block change, chunk load or unload, and every `SURFACE_CACHE_SECS`.
- **Collision in quadrants** (`VoxelMesh.collision_parts`, `VoxelBuild`, `NearRing.staggers_collision`).
  Jolt builds a `ConcavePolygonShape3D`'s mesh lazily, when its body enters the world, on the main thread;
  Godot queues a worker's `set_faces` to the main thread, so the build cannot move to a worker. A full
  chunk's soup is cut into four shapes on the worker instead. A chunk off the body's own ring lands with
  one and takes the rest one per pump step; the body's own chunk takes all four at once. Its ring lands with
  one too and takes the rest one quadrant per pump step in the same tick while the budget lasts: all four at
  once overran the 4 ms pump budget by a whole chunk (walk's worst-5% `chunk_attach_collision` 7.2 → 4.3 ms,
  flight main thread 5.4 → 2.7 ms per attached chunk, local). PR #523's second CI run failed walk at 24.6 ms
  on a runner ~30% slower across the board (render and physics too); the first passed at 18.7 ms.
- **Fill patches** (`DistantTerrain.FILL_BUDGET_USEC`).

What is left in walk (profiled means): creature walking and position updates ~3 ms for ~150 creatures,
`creature_sync` ~1.3 ms, chunk mesh attach ~1 ms, one collision quadrant ~2 ms.

## Findings

- The GDScript fallback is not in use: the report says `native_builder: true` with the native library
  loaded, and CI now fails when it does not.
- Physics is under 1.5 ms p95 in every gated step.
- Phase 174: all three gated steps were over the 16 ms target. Phase 183 brought them under it (see
  "Process time (Phase 183)").

## Release build: the flight step (Phase 248)

Every other playtest run uses the editor binary with the `template_debug` native library. The
`release-flight` CI job exports the **Linux Playtest** preset (the Linux preset plus the `playtest`
feature tag, the only thing that lets a release build run `--playtest-bot`; the shipped Linux preset
ignores the flag) with the `template_release` export template and native library, plays
`--playtest-only flight` once, and writes the table below to the step summary with
`tools/flight_report.py`. Report only: nothing is gated but a crash, a missing report or the release
library not loading. Phase 239 sets its streaming targets from the release column.

Local box, 2026-11-10, llvmpipe, `opengl3`, one run each on the same commit, pinned seed and player:

| Flight step | Release export (template_release) | Editor (template_debug) |
|---|---|---|
| Builder (native library) | True | True |
| Step verdict | True | True |
| Speed (m/s) | 270 | 270 |
| Ground under the body built (% of samples) | 100 | 98 |
| Reach ring built, mean (%) | 52 | 31 |
| Reach ring built, worst (%) | 33 | 11 |
| Chunks attached | 228 | 145 |
| Main-thread ms per attached chunk | 2.66 | 4.46 |
| Window crossings | 88 | 89 |
| Worker ms per crossing | 11.7 | 10.3 |
| p50 process (ms) | 12.9 | 17.8 |
| p95 process (ms) | 25.3 | 33.1 |
| p95 render (ms) | 137.9 | 165.8 |
| Chunk builds | 400 | 277 |

The release build attaches about 1.6× the chunks in the same 12 s flight for about 60% of the
main-thread time per chunk, and keeps the reach ring better built (52% against 31% on average). The
editor numbers in every other section of this file therefore understate what a player's build does.
Worker time per crossing is about equal: the native builder does that work, and its release and
debug libraries are both optimised builds of the same code. One run each; CI's runner numbers come
from the job's summary.
