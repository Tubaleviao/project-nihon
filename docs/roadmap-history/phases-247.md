## Phase 247 — Ground cover: grass and bushes by biome, culled by distance

Trees use `multimesh_pool.gd` and impostors (Phase 23). Natural ground has no grass or bushes.

- Ground cover per biome in the fabric (separate PR): plant kinds, density, and the terrain materials
  they grow on (grass on grass, none on rock or snow). Each kind also carries the placement filters of
  GDVoxelTerrain's `JarTerrainPopulator` (revised 2026-11-25): a slope range (from the mesh normal),
  an altitude band, a scale range and whether it aligns to the surface normal (grass does, bushes stay
  upright).
- A dug, filled or flattened surface (Phases 300–301) shows soil or rock, not the biome's surface
  material, so nothing grows on it: the material filter reads the drawn vertex's dominant weight.
- Placement is a pure function of (seed, tile), so every client puts the same tufts in the same places.
  It is client-only, never synced, and absent on the headless server.
- **On the drawn surface** (Phase 249, ported from godot_voxel's instancer, MIT notice in the file and
  a row in `native/THIRD_PARTY.md`): (seed, tile) decides whether and what grows and its jitter; the
  height and normal come from the chunk's built mesh (the triangle under that point), so a tuft never
  floats or sinks where the smooth surface sits off the run top. Each plant kind has a level of detail:
  grass only on full-detail chunks, bushes on coarse ones too. A rebuilt chunk re-emits from its new
  mesh, so nothing is saved.
- Drawn with the MultiMesh pool in cells around the camera, with a density that falls with distance,
  and gone past a fade distance set by the graphics option. A wind sway in the vertex shader. A placed
  block or a mined tile removes the cover there.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass. A `tools/check_*.js` rejects ground cover on a material
  that is not a terrain material.
- Suite tests: placement is identical for the same seed and tile, nothing grows on rock, snow, water
  or a placed block, nor on a slope or altitude outside its kind's range, nor in a fresh dig (Phase
  300), and density falls with distance.
- The playtest `walk` and `flight` steps meet their budgets with ground cover on.

**Done.** Fabric half: `fabric/gameplay/ground_cover.js`, its validator and `tools/check_ground_cover.js` (CI). Runtime:
`GroundCoverRules` (pure placement from (seed, tile) and a tile's site; `ranked_plants` gives every plant a density
threshold, so thinning with distance removes plants and never moves them), `MeshSurface` (the drawn surface's height and
normal under a point, and `build_index` / `sample_indexed`, a per-mesh triangle grid at tile resolution so a point
query reads its own cell instead of the whole index buffer), `GroundCoverEmit` (one chunk's cover from its built arrays:
site per tile from the dominant vertex weight of CUSTOM0/CUSTOM1, slope from the normal, altitude, detail level, a
placed-block triangle on top; run on a worker, about 0.15 to 0.35 s a chunk), `GroundCover` (the node: a chunk
announces its arrays on `GameBus.chunk_surface_built`, a worker emits once the chunk is within the fade distance, the
main thread uploads one MultiMesh buffer per mesh group and 16 m quadrant under the chunk's root; density falls with
distance as one `visible_instance_count` per cell, set five times a second, nothing walks tiles on the main thread;
a rebuilt chunk (placed block, mined tile, any edit) re-emits from its new mesh and swaps the cover in when ready),
`GroundCoverMeshes` and `ground_cover.gdshader` (placeholder tuft and bush made in code, wind sway in the vertex
shader, off with the low-quality tree-sway switch), the `ground_cover_distance` option (`nihon/graphics/ground_cover_distance`,
metres, 0 turns it off; `options.ground_cover_distance` in both locale columns). Grass only on full-detail chunks,
bushes on coarse ones too. Client-only: `GroundCover.attach` makes nothing on a headless boot, and the signal has no
listener on a server. It uses one MultiMesh per cell rather than `MultimeshPool` (the pool sets one instance at a time;
a chunk's cover is uploaded as one buffer). Tests: `ground_cover_tests.gd`, `mesh_surface_tests.gd`. Playtest with cover
on (3 runs): `walk` median p95 process 8.6 ms (budget 18 ms, limit 22.5), `flight` 36.3 to 36.9 ms p95 process, ground
under the body 100%, and every flight check of `check_playtest_budget.py` passes.
