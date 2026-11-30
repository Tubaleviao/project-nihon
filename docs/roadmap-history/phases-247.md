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
- Drawn with one MultiMesh per kind and distance band under each chunk's root, with a density that falls with distance,
  and gone past a fade distance set by the graphics option. A wind sway in the vertex shader. A placed
  block or a mined tile removes the cover there.

**Acceptance criteria** (all met)
- `npm run validate` and `check-drift` pass. A `tools/check_*.js` rejects ground cover on a material
  that is not a terrain material.
- Suite tests: placement is identical for the same seed and tile, nothing grows on rock, snow, water
  or a placed block, nor on a slope or altitude outside its kind's range, nor in a fresh dig (Phase
  300), and density falls with distance.
- The playtest `walk` and `flight` steps meet their budgets with ground cover on (gated by `perf.yml` on the PR; not run locally).

**As built.** Fabric `GroundCover` (`fabric/world/ground_cover.js`, checked by `tools/check_ground_cover.js` in CI): two kinds,
`GrassTuft` (full-detail chunks, leans with the surface) and `Bush` (coarse chunks too, upright), each with the terrain
materials it grows on (the dug-ground material is refused), per-biome density per 100 m², slope and altitude bands, scale
range and wind sway. Runtime: `src/terrain/ground_cover_rules.gd` (pure plan from the chunk's built mesh: hash of
(seed, tile), the triangle under the point, the dominant vertex weight) and `src/terrain/ground_cover.gd` (one
`MultiMeshInstance3D` per kind and distance band as a child of the chunk root, so a rebuild or unload takes it along;
`visibility_range_end` culls, three bands thin the density with distance; `ground_cover.gdshader` sways). The graphics
option `ground_cover` (off, near, normal, far) sets `nihon/graphics/ground_cover_distance`. Suite: `ground_cover_tests.gd`.
