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

- The bot exits 1 when a step's p95 process time is over `budget × 1.25`.
- CI runs the bot 3 times with `--playtest-no-budget` and `tools/check_playtest_budget.py` gates the
  **median** of the three p95s against the same `budget × 1.25`, so one noisy run on a shared runner
  does not fail an unrelated PR. It also fails when `native_builder` is not `true`.
- Fixture: an injected 40 ms step fails the gate (`_test_playtest_budget_gate`).

## Budget table

Target for every step: p95 process time ≤ 16 ms. Since Phase 183 the budget IS the target: the gate is
16 ms × 1.25 = 20 ms for every step, except walk, craft and fight, whose budgets are 18, 24 and 23 ms (22.5, 30 and 28.75 ms) per the table.

| Step | Budget p95 process (ms) | Target (ms) | Measured p95 process (ms) |
|---|---|---|---|
| walk | 18 | 16 | 18.7 (CI) / 15.2 (local); 20.2 (CI, main, 2026-10-30) |
| craft | 24 | 16 | 11.6 (CI) / 11.8 (local) |
| fight | 23 | 16 | 9.4 (CI) / 5.5 (local) |

"Measured" is the median of three runs on CI (GitHub runner, llvmpipe, the gate run of PR #523) and on
the local box (2026-10-28, llvmpipe, `opengl3`, native builder loaded) on
the pinned `PlaytestBot.WORLD_SEED` and `PlaytestBot.PLAYER_ID`. Per-run p95: walk 15.2 / 15.6 / 15.2,
craft 12.1 / 11.8 / 11.6, fight 5.4 / 5.5 / 5.7.

The current budgets, all with a 16 ms target:

- **walk 18 ms** (limit 22.5 ms): CI walk sat closest to the limit (18.7 of 20 ms), and main's gate then failed at
  20.2 ms with no change in the walk path (runner spread, PR #538).
- **craft 24 ms** (limit 30 ms): main's 3-run median read 28.7 ms against 25.0 on 2026-12-20 with no change in the
  craft path (PR #928). The 11.6 ms measured above still holds locally (13.4 ms in a `--playtest-profile` run,
  2026-12-22); the 39–46 ms medians that followed came from slow runners, below.
- **fight 23 ms** (limit 28.75 ms): main's 3-run median read 20.4 ms against 20.0 on 2026-12-07, so PR #827 set it to
  18 ms; it then read 25.3 ms against 22.5, again with no change in the fight path, and PR #877 set it to 21 ms.
  Five of the 19 normal-runner runs under "Slow runners" then read 26.5–28.3 ms against 26.25, on unrelated commits. The step is
  about 40 frames long, so its p95 is its second-worst frame; a `--playtest-profile` run (2026-12-22, local: 20.3 ms
  p95) put 12.8 ms of the worst frames in `creature_ai`.

### Slow runners

GitHub hands out runners of two speeds. Over the 30 runs of Perf on main from 2026-12-17 to 2026-12-22, the record
flight's worker time per crossing (every chunk at full detail: the same work on every run) read 78–108 ms on 19 of
them and 125–146 ms on 11, with nothing between, and the budgets followed the machine, not the code: the
same commit (`cd172cc3`) read craft 23.5 ms on one and 43.3 ms on the other.

| Runner | Worker ms per crossing | walk | craft | fight |
|---|---|---|---|---|
| normal (19 runs) | 78–108 | 11.9–20.1 | 13.7–29.8 | 10.6–28.3 |
| slow (11 runs) | 125–146 | 22.6–27.0 | 39.0–46.1 | 14.6–20.4 |

That worker time is the game's own code, so a change that slowed the full-detail build would have read as a slower
machine. Since Phase 393 every run times a fixed workload instead, which calls no game code
(`src/tests/runner_calibration.gd`, `calibration` in the report), and `tools/check_playtest_budget.py` places each
budget by the median of it: @@CAL@@. At the normal
time or under, a step has its normal budget; at the slow time or over, walk 22 ms (limit 27.5) and craft 38 ms (limit
47.5); in between, a budget in the same proportion. The bot's own verdict on a single local run uses the normal budgets.

@@TABLE@@

**Raising a budget.** Each budget must be the last entry of its `raises` list in `docs/perf/playtest-budget.json`, with
a date, the pull request and the cause; CI fails otherwise. "Runner noise" is no longer a cause for walk or craft: the
calibration accounts for it. The rise of the green medians that led to Phase 393 (walk 9–13 → 17–19 ms, craft 7–14 →
19–21 ms) was read with the two kinds of runner mixed: the table above has both kinds, and one commit read craft at
23.5 ms on one and 43.3 ms on the other.

The same spawn on the commit before Phase 183 measured
locally
walk 59.8 / 41.3 / 42.6, craft 19.8 / 20.7 / 20.5, fight 12.2 / 11.6 / 12.2.

Phase 174's numbers (walk 27.3 CI / 25.6 local, craft 22.6 / 27.1, fight 7.5 / 18.0, budgets 40 / 45 / 35)
were taken on a spawn that changed every run: see "Process time (Phase 183)" below.

p95 wall frame time on the same runs (llvmpipe): walk 95 ms, craft 120 ms, fight 104 ms. It is recorded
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
