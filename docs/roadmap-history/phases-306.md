## Phase 306 — Far ground looks like near ground: no rock streaks from the level of detail

Owner's playtest, 2026-11-29 (screenshot: grey, rock-looking cuts across far grass that vanish up close): the level
of detail shows, and it shows as a different material. LOD chunks take their material weights from their own coarse
mesh: `VoxelLod.build_lod_arrays` (`src/terrain/voxel_lod.gd` ~124–137) calls `TerrainWeights.apply_at`, which reads
the slope from the coarse vertex normals (`acos(normals[i].y)`, `src/terrain/terrain_weights.gd` ~476) and blends
rock in by slope (`smoothstep` around `slopeMin` ± 8°, ~169–172). A coarse, faceted normal is steeper than the
ground it stands for, so far grass turns to rock along ridges and folds. The distant ring does not use the weights at
all: it colours by altitude only (rock from 150 to 300 m, `src/terrain/distant_terrain.gd` ~295–305), so it can
disagree with both.

- LOD weights are computed from the ground they stand for, not from the coarse mesh: the slope at a LOD vertex is
  the full-detail slope at that point (the generator's gradient at the full-detail cell size, or the mean of the
  full-detail normals it covers), and the biome and altitude terms are the same ones the near chunks use.
- The distant ring uses the same material rule (biome, altitude band, slope from the same source) and draws the
  terrain materials' colour or a low-mip texture, instead of its altitude-only palette.
- The cross-fade between levels (Phase 243) blends the same materials, so a level change is not seen as a material
  change.
- Dug and built ground (Phases 300–301) shows its edited material at every level that draws it.

**Acceptance criteria**
- Suite: over a sample of tiles across biomes (grassland, forest, hills, mountains), the dominant material at each
  LOD level matches the full-detail dominant material at the same point in at least 95% of samples, and grass is
  never drawn as rock on ground whose full-detail slope is below the rock threshold.
- Suite: the distant ring's material at a point matches the full-detail rule at that point (same sample bar).
- The playtest `horizon` and `flight` steps meet their budgets.

**Implemented** (`src/terrain/distant_paint.gd`: the distant ground's colour from the same `TerrainWeights.weights` rule as the near chunks, with a biome, an altitude and a slope read from the generator over a tile (`SLOPE_STEP`), and a flat colour per layer in place of the altitude-only palette; `src/terrain/voxel_lod.gd`: `full_detail_slopes` feeds `TerrainWeights.apply_at` instead of the coarse mesh's normals, and `mark_edited` draws an edited cell in the dug-ground layer; `distant_terrain.gd` (square, strips, skirt, polar rings) and `distant_bands.gd` paint their vertices with it). The cross-fade between levels needs no code: every level now takes its weights from the same rule. No fabric change. Tests: `src/tests/suites/lod_rings_tests.gd` (levels 1–3 over several biomes at the 95% bar, no rock on flat ground, the distant painter, the dug cell). The `horizon` and `flight` playtest budgets are gated by CI's playtest run.
