# Roadmap history — Phase 319

## Phase 319 — Terrain cleanup sweep: ground cover, the planet bake, the drawn-ground probe and the chunk cache (done)

**Built.** #779: `GroundCover.ground_cover_for` takes the chunk's ring distance and plans nothing past the fade
(`GroundCoverRules.ring_in_range`, also on the build worker), one shared material per kind, a fade margin and
`VISIBILITY_RANGE_FADE_SELF` on each band, `GroundCoverRules.layer_share` (barycentric blend of every layer weight, at
least `MIN_LAYER_SHARE`), `GameSettings.ground_cover_metres` ("normal" is the fabric base, choices from the table),
`cellTiles` removed from the fabric. #761: `TerrainSlice.set_world_seed(..., async_bake)` / `begin_bake_async` run the
bake on a `BakeJob` worker and fire `bake_adopted` (the client's snapshot handler awaits it); the x-seam wrap
(`_test_bake_wraps_seam`, bake version 18) and the baked river surface against the baked ground
(`_test_bake_runtime_carve`, `_test_bake_hydrology`) were already built with Phases 232 and 302 and keep their tests.
#787: `DrawnGround.surface_at` reads a 128 m cell index rebuilt on `ChunkSurface.generation`, far LOD surfaces hold no
vertex grid (`probe` false, tested), `CameraClearance.voxel_length` keeps its tile runs for `KEEP_MS`. #759: the mesh
key folds a digest of the mesher scripts and terrain materials (`DiskChunkCache.mesher_digest`, no `MESHER_VERSION`),
`probe` answers from the key index and the scanned entry table (`region_probes`), `_scan` runs on a worker
(`async_scan`), `encode` and `gen.write` run on cache workers (`flush_gen_write`), the crowd `combat_hit` rate is
tested, `chunk_manager.gd` lost its joined line, and `playtest_bot.gd` / `net_harness.gd` gave steps to
`playtest_mount.gd`, `playtest_harvest.gd`, `net_harness_damage.gd` and `net_harness_gesture.gd` and lost their `;`
joins (audit test). Left as is, with reasons: `_has_placed` scans runs only on a build that already walks them (worker),
the region file's `remove` rewrites a tail only at the byte cap, the coarse seam strips and the shared gather helper
stay as they are (worker-side cost, no measured budget breach), and the mesh key still omits a guessed neighbour map.

Filed by autopilot on 2026-12-08 to bring the open `autopilot-followup` issues back under the debt cap of 10 (13 open
on that day). Four terrain review leftovers, every item resolved (fixed, or closed with a test or a comment that
records why it stays):

- **#779 (ground cover, Phase 247):** plan ground cover on the build worker or skip chunks beyond the fade
  (`voxel_build.gd` `build_chunk`); one cached `ShaderMaterial` per kind instead of per-instance sway uniforms; a fade
  margin on the cover bands; `game_settings.gd` derives the `ground_cover` choices from `GROUND_COVER` and reads the
  fade base from the fabric; implement or remove the unused `cellTiles` and the stale "pool" wording; the material
  filter reads every layer weight at the tuft, not the nearest vertex's dominant one.
- **#761 (planet bake, Phase 245):** `TerrainSlice.set_world_seed` bakes off the main thread behind the Phase 302
  progress screen; the baked river surface takes its macro height from the bake; `PlanetBake._fill`, `_steepest` and
  `erode` wrap in x like the rest of the planet. Changing bake output bumps `WORLDGEN_VERSION` (history line, golden
  values) and is gated by the chunk record version (stable-world rule).
- **#787 (drawn-ground probe, Phase 305):** `DrawnGround.surface_at` indexes surfaces by chunk key instead of walking
  the `drawn_ground` group per query; far LOD `ChunkSurface`s drop their vertex grid (or build it only near the
  player); `CameraClearance.arm_length` keeps its tile-run cache across frames while the camera stays in one tile.
- **#759 (terrain, disk cache, combat, line cap):** the meshing, chunk disk cache (encode and `gen.write` in the
  worker, an in-memory key index for `probe`, no main-thread `_scan`, a digest of the mesher scripts and material
  table in `key_of` instead of the hand-bumped `MESHER_VERSION`) and coarse-seam items; the crowded-fight
  `combat_hit` rate check; the `chunk_manager.gd` one-line cleanup; `playtest_bot.gd` and `net_harness.gd` each lose a
  step to its own file and their `;`-joined statements are unpacked.

**Closes:** #779, #761, #787, #759

**Acceptance criteria**
- #779: suite tests that a chunk beyond the cover fade plans no ground cover on the main thread, that cover of one kind
  shares one material, and that a tuft is not placed where the dug or edge layer weight exceeds its filter;
  `npm run validate` / `check-drift` pass with `cellTiles` removed or read.
- #761: suite tests that `set_world_seed` returns before the bake finishes and the world waits on it, that a river cell
  beside the x seam continues across it, and that the baked river surface sits within its tolerance of the baked
  ground; `_test_worldgen_golden` updated with the bump.
- #787: suite test that `surface_at` returns the same surface as the group walk on a sample of points, and that a far
  LOD surface holds no vertex grid.
- #759: suite tests that `DiskChunkCache.key_of` changes when a mesher script digest changes, that `probe` answers from
  the key index without the region lock, and that a crowd of 8 attackers stays inside the `combat_hit` rate limit;
  `playtest_bot.gd` and `net_harness.gd` are under 2,800 lines and no line in them joins statements with `;`
  (an audit test enforces both).
- The headless suite is green on both boot paths, `tools/net_harness.sh` passes and the playtest `walk`, `flight` and
  `revisit` steps stay inside their budgets.
