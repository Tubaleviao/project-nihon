# Roadmap history — Phase 239

## Phase 239 — Streaming that keeps up

The window loads a fixed one-chunk lead whatever the speed (Phase 42), and Phase 194 orders the queue
along a fast flyer's lane. The pool runs every core but one all the time (`default_builds_in_flight`).
Attached meshes and collision land on the main thread as whole nodes.

- **Lead by speed:** the prefetch distance grows with the local body's speed (`ceil(speed ×
  LEAD_SECONDS / 32 m)`, capped), and the extra ring is queued only in a cone along the velocity. A
  standing player keeps today's window.
- **Adaptive workers:** the in-flight cap starts at half the cores (at least 2). It rises toward cores
  − 1 while the queue grows or the ground under the body is missing, and falls back after a few
  seconds with an empty queue. Fewer busy cores at rest is what keeps the fans down.
- **Attach budget:** at most `ATTACH_BUDGET_MS` of mesh and collision attach per frame. The chunk under
  a body attaches at once, whatever the budget. Meshes go in through `RenderingServer`
  (`mesh_add_surface_from_arrays`, an instance) instead of a new `MeshInstance3D` per chunk.
- The release build and its measured `flight` numbers come from Phase 248, which runs first: this
  phase's budgets are checked on the editor build as before, and the release numbers are recorded
  beside them.

**Acceptance criteria**
- Suite tests on the pure lead function: 0 m/s gives today's window, 90 m/s gives a deeper lead only
  inside the velocity cone, and the cap holds.
- A suite test on the pure worker-cap function: it rises under a growing queue, falls after the idle
  time, and never leaves [2, cores − 1].
- A suite test attaches 20 built chunks in one tick with the budget set low: only the chunk under the
  body and what fits the budget attach, and the rest attach on later ticks, nearest first.
- The playtest `flight` step: ground under the body in at least as many samples as the current floor,
  and the worker ms per crossing no worse than its budget.

**Implemented** (pure policy in `src/terrain/chunk_stream_policy.gd`; wiring in `chunk_build_queue.gd`): the
lead is `ceil(speed × 1.5 s / 32 m)` chunks, capped at 6, queued in a 45° cone along the body's
velocity; the steady worker cap starts at half the cores and moves once a second inside
[2, cores − 1]; `apply_finished_builds` stops at `ATTACH_BUDGET_MS` (3 ms) except for the chunk under
the body; the ground surface of a chunk is a `ChunkSurface` (RenderingServer mesh and instance) when
`VoxelBuild.render_server_surfaces` is on (the game, not the suite's rigs). The `flight` step is gated
by CI's playtest run; no release-build numbers were recorded in this PR.
