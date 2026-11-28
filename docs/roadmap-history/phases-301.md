## Phase 301 — Shaping the ground: fill, flatten and smooth, and a dug surface that shows what it is

Phase 300 removes ground; building needs the other half. GDVoxelTerrain also paints the edit's
material onto what it touched, which is what makes a dig read as a dig.

- **Fill:** smooth union of the brush with the ground, spending the carried loose material (soil,
  sand, gravel) by volume, at the same unit volume as Phase 300's yield. The added spans are natural-
  ground spans of that material (not placed blocks), so they mesh smooth and can be dug again.
- **Flatten:** the first hit sets a target plane; each hold removes ground above it and fills below it
  within the brush; what it removes yields as a Phase 300 dig, and the fill is paid from the
  inventory as above. Roads (Phase 235) and the tower's
  levelled ground (Phase 213's step) use it.
- **Smooth:** each hold relaxes the column tops in the brush toward their neighbours' mean, conserving
  volume (what one column loses its neighbours gain, so nothing is created), in whole `STEP_HEIGHT`
  steps. Like the dig, it moves natural spans only: a placed block neither moves nor takes ground.
- **A dug surface shows what it is:** `terrain_weights` reads, per vertex, how deep the exposed run
  top lies under the column's natural surface: within `topsoilDepth` it weighs the biome's soil
  material, below it the host rock, and on a vein its ore tint; a filled span shows its own material.
  The biome's surface material (grass) shows only on untouched natural ground, so a fresh pit is a
  brown hole with stone at its bottom. Phase 247 grows nothing on it.
  Phase 300 already landed the first step (`TerrainWeights.apply_dug`: any vertex a step under a dug tile's
  natural top weighs the fabric's one `dugGround` material); this phase replaces it with the depth rule above.
- All three ops go through Phase 300's rasteriser, wire op, prediction and host checks; the fabric
  gives each tool the ops it can do (a shovel all three, a pick none of them).

**Acceptance criteria**
- `npm run validate` and `check-drift` pass, and Phase 300's validator covers the new ops.
- Suite tests: a fill spends exactly the inventory volume it adds and is refused with too little in
  the pack; a flatten leaves every column in the brush within one `STEP_HEIGHT` of the target plane;
  a smooth changes no total volume (sum of column heights) and lowers the largest step in the brush.
- Suite tests: on a column dug 1 m into a biome with `topsoilDepth` 3 the exposed vertex's dominant
  weight is the soil material; dug 4 m it is the host rock; an untouched column keeps the surface
  material; a filled column shows the fill material.
- A `tools/net_harness.sh` step: a flatten from one client gives identical runs on the host and the
  other client.

**Progress:** the fabric half landed: `DigBrushes` (`fabric/gameplay/dig_brushes.js`) now lists per tool the ground ops it
can do (`brushes.<tool>.ops`: the stone shovel `dig, fill, flatten, smooth`; the picks and bare hands `dig` only), the
loose materials a fill may spend (`fillMaterials`: Soil, Sand; there is no Gravel material yet, so none is listed),
`shapeSeconds` (1 s per fill, flatten or smooth hold, divided by Mining like a dig) and `smoothMaxSteps` (1: the most
`STEP_HEIGHT` steps a smooth hold moves a column top, bounded 1 to 4), `flattenToleranceSteps` (1: flatten leaves every column within that many steps of the plane) and the fill spend order (`fillMaterials` order). Phase 300's validator rejects an unknown op, a missing `dig`, a
shaping op on a pick or hands, and a fill material that is not loose natural ground; `tools/check_dig_brush.js` proves each.
The depth rule needs no new biome field: biomes already carry `soilMaterial` and `topsoilDepth`; the host rock is picked at
runtime by `OreField.host_material` (not in the fabric), and `dugGround` stays because `TerrainWeights.apply_dug` reads it
until the runtime replaces it. The runtime half landed (2026-11-28): `src/terrain/ground_shaping.gd` (geometry), `voxel_shape.gd` (host plan, spend, wire op `shape`), `ground_shaping_wiring.gd`, the shovel-mode key N (`src/player/shovel_mode.gd`), filled spans as natural `add` ops tagged `fill`, the depth rule in `TerrainWeights.apply_dug` (soil within `topsoilDepth`, the `Terrain<host material>` layer below, fills by their own layer) and harness steps `ground_flatten_synced` and `ground_flatten_host`. The ore tint on a vein stays the mesh's deposit tint, not a weight.
