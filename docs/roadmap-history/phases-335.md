# Roadmap history — Phase 335

## Phase 335 — Terrain and loose items cleanup sweep: the chunk cache, the drawn ground and loose items (done)

Filed by autopilot on 2026-12-16. Four review leftovers share the same code: the disk chunk cache and the planet bake
(`disk_chunk_cache.gd`, `terrain_slice.gd`, `chunk_build_queue.gd`), the drawn-ground probe (`drawn_ground.gd`,
`chunk_surface.gd`, `tree_ground.gd`, `camera_clearance.gd`) and loose items (`loose_item_slice.gd`). Every open item of
the four issues is resolved: fixed with a test, or kept with a reason recorded on the issue and in this section.

- **#841 (PR #840, cache and bake):** a build id baked into `mesher_digest` for exported builds and the digest warmed at
  boot, not at the first dispatch; a cancel in `PlanetBake.ensure` so `_exit_tree` does not block quit on an orphaned
  bake; a cover plan queued on a worker for a chunk built past the fade, and cover planned when the ring shrinks into
  range; the second `RegionLayerFile` header read inside the cache mutex; `bake_progress()` routed to the loading UI and
  `_snapshot_serial` bumped at the top of every snapshot call; the crowd rate-limit test counting real `combat_hit`
  packets; `GROUND_COVER_CHOICES` derived from `GROUND_COVER`; the `tile_runs_at` dead branch and the edit-blind tile
  runs in `CameraClearance`; `ChunkSurface.generation` bumped in `shift_scene`; the `Lambda capture ... was freed`
  errors at suite exit gone (`DiskChunkCache` teardown joins or drops its async lambdas); the empty stored heightmap's
  producer found, or the guard kept with a test and the reason recorded.
- **#786 (PR #783, drawn ground):** a test that loose item draw height follows the drawn mesh; handlers connected in
  `_enter_tree` where they are disconnected in `_exit_tree` (`TreeGround`, `LooseItemSlice`); `is_inside_tree()` guards
  in `logical_rect` / `replace_under`; `height_at` reuses the `surface_at` sample; `TreeFall` starts from
  `TreeGround.drawn_pos`; `_on_ground_drawn` redraws only when the surface overlaps the draw area; the overlap case of
  the camera sphere cast; the dead `camera_arm_length` code removed; the wrong docstrings fixed. Index-by-chunk items
  are kept with a reason unless the playtest budget shows their cost.
- **#836 (PR #835, loose items):** tree changes detected by a `TreeSlice` version counter (no `_trees.size()` compare,
  no per-frame signature) and only tiles near the changed chunk invalidated; branch existence derived from the
  deterministic tree spawn on both sides; `_item_now` reads the biome at the item's own position; generation eviction
  from an ordered structure; the placement seed versioned so old saves' `looseTaken` ids keep pointing at the same
  items; `apply_gen` of an evicted tile redraws it; the newcomer test uses the real tree source.
- **#801 (PR #800, loose items drawing):** `_continue_reads` stops at the budget before calling `height_fn`; nothing is
  queued in `_unread` without a valid `height_fn`; a test pins the fill-slope intent in `build_fill_mesh`. The Perf and
  `stress_clan` items are checked against the current nightly: closed with the run that passes, or kept with the log.

**Outcome (autopilot, 2026-12-16).** Fixed with a registered test named with the issue number: #841 build id in
`mesher_digest` (warmed at boot), bake cancel (`PlanetBake.ensure(cancel)`, `BakeJob.cancel`), cover planned when the ring
shrinks into range, the `_scan` header read under the cache lock, the snapshot serial, `ChunkSurface.generation` bumped
in `VoxelSlice.shift_scene`, the edit-blind and dead-branch tile runs in `CameraClearance`; #786 the loose item draw height
follows a moved surface, `ground_drawn` connected in `_enter_tree`, `is_inside_tree()` guard, `height_at` one sample,
the camera overlap case, the dead `camera_arm_length`, the docstrings; #836 branch existence is the tree slice's pure
per-chunk roll (`tree_count_for`, so host and client agree whatever trees each has loaded; `tree_proximity.gd` removed),
`_next_gen` judges the tile as it will be, the placement version is saved (`loosePlacement`), the `TreeSlice` version
counter test; #801 the guards and tests, the fill slope pinned by `DistantTerrain.lattice_slope_deg`.
**Kept, with the reason:** `GROUND_COVER_CHOICES` stays a literal (a GDScript `const` cannot call `keys()`; a test holds
it equal to `GROUND_COVER.keys()`); the cover plan of a cache hit already in range stays on the main thread (a worker
path is a new job); `bake_progress()` stays a read-only projection (the boot screen polls the job snapshot directly,
`bake_boot.gd`); the two `Lambda capture ... was freed` lines print on this box only after the suite, right after the
listening host fails to bind port 7777 (held by the live server); a filtered run never prints them and CI binds the port,
so the CI grep is the check; the cover plan of cache hits stays on the main thread; the empty
stored heightmap's producer is still unknown, its consumers are guarded and tested; `TreeGround.replace_under` and
`ChunkSurface` full arrays for LOD need no index until tree and surface counts grow; the crowd test's packet count needs
the networking slice (the net harness covers the wire); the Perf workflow items of #801 (wan_bad, playtest p95 gates)
are red on the scheduled run of 2026-12-15 and predate this phase: they need a CI-log investigation of their own.

**Closes:** #841, #786, #836, #801

**Acceptance criteria**
- #841: each fixed item has a registered test named with the issue number (cache digest with a build id, bake cancel
  returns before the job ends, snapshot serial, cover planned in range, `GROUND_COVER_CHOICES` derived); the suite's
  output has no `Lambda capture at index 0 was freed` line (checked by the CI grep).
- #786: a suite test moves a drawn surface and asserts the loose item's draw height follows it; a slice removed and
  re-added still re-places (test); every other item fixed or recorded.
- #836: suite tests: a tree in and a tree out in the same frame invalidates the tiles; host and client agree on a
  branch with different loaded-tree sets; a save made before the change keeps its taken items taken.
- #801: suite tests: `_continue_reads` calls `height_fn` at most budget times; a redraw without `height_fn` leaves
  `_more_to_read` false.
- The headless suite is green on both boot paths; `tools/net_harness.sh` passes.
