# Roadmap history — Phase 285

## Phase 285 — Grass without black spots

Owner's playtest, 2026-11-19: the grass ground texture shows black spots. First suspect, on the art side: the prod
`grass_albedo` may carry near-black texels that mipmaps spread (assets A44); check the prod map and its mipmaps
before changing the shader. In `src/terrain/terrain_material.gdshader` the blend sum cannot reach zero from dark
texels: the layer with the highest `height[i]` always adds `b = blend_depth`, so `sum >= blend_depth`. The shader
can still draw black or NaN where `blend_depth` is set to 0 (`col / sum` with `sum == 0`), where the blended
normals cancel (`normalize(nrm)` of a zero vector), and where every layer weight is at or below 0.002 (all
heights −1, `col` stays zero, black albedo); a vertex with total weight under 0.01 takes the vertex `COLOR` path
instead, so a dark vertex colour there also shows as a dark spot.

- The shader guards both divisions (`max(sum, 1e-4)`, a fallback normal when the length is near zero) and never
  outputs NaN; when no layer passes the 0.002 cut, the largest-weight layer is used alone instead of black.
  `blend_depth` is clamped above zero (`hint_range` minimum > 0).
- The blend height comes from a per-layer height value (the albedo luminance remapped and clamped to a floor per
  layer in the fabric `terrain_material` entity), not raw brightness, so no layer's dark texels all lose at once.
- A GDScript mirror of the blend (`terrain_weights.gd` already mirrors the vertex side) computes the pixel weights
  for tests.
- The terrain map loader rejects (logs and uses the placeholder) a map whose mean luminance or darkest-1% texels
  fall below fabric-set floors, so a broken prod map cannot ship black ground.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the height floors; the validator rejects a floor outside 0–1.
- Suite: the GDScript blend mirror returns finite weights summing to 1 for zero vertex weights, all-black
  albedo and a zero normal, and picks the largest-weight layer when every weight is at or below 0.002; the shader
  source contains the two guards and a `blend_depth` minimum above zero (source audit).
- Suite: a synthetic map whose darkest 1% is black is rejected by the loader and the placeholder used; the public
  grass placeholder passes.

**Done.** Fabric `heightFloor`, `minMeanLuminance` and `minDarkLuminance` per terrain material (validated 0–1,
`tools/check_terrain_materials.js`); the shader floors the blend height per layer, guards both divisions and the
normal, always draws the heaviest layer and has `blend_depth` as `hint_range(0.01, 1.0)`; `src/terrain/terrain_blend.gd`
mirrors the blend; `TerrainMaterial.checked_albedo` refuses a dark map for the placeholder. The art-side check of
the production `grass_albedo` (assets A44) stays with the assets repo.
