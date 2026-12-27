# Roadmap history — Phase 329

## Phase 329 — Grass stops reflecting light like water

Owner's playtest: the grass ground reflects light, so it looks like water.

Grass is not a separate material: it is layer 0 of the triplanar terrain shader (Phase 242,
`src/terrain/terrain_material.gdshader`, layers from `fabric/world/terrain_materials.js`). The shader never sets
`SPECULAR` (Godot's default 0.5 applies), and its `ROUGHNESS` is sampled per pixel from each layer's roughness map
(`textures/terrain/grass_roughness`). Low values in that map, or the default specular, make grass glossy. The first step
measures which: the mean of the grass roughness map, and a render with specular forced to 0.

- Fabric: the `terrain_material` entity gains a `roughnessMin` (a floor on the sampled roughness) and a `specular`
  value, per layer. Grass sets the matte floor and a low specular; the other layers keep values that change nothing
  until the owner tunes them. Generated resources match.
- Runtime: the terrain shader takes both as per-layer uniforms, writes `ROUGHNESS = max(sampled, floor)` blended by
  the layer weights, and writes `SPECULAR` from the blended specular, on the full and the low path. If the measurement
  shows the grass roughness map itself is wrong, the placeholder map is fixed too (and the production map gets an issue).
- Water is not a terrain layer and is not changed.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass.
- `tools/check_terrain_materials.js` (in CI; the spec called it `check_ground_material.js`) fails when a `terrain_material` has `specular` outside 0–1, a `roughnessMin`
  outside 0–1, or when the grass layer's `roughnessMin` is below the matte minimum.
- Suite: the terrain material built from the fabric passes the grass layer's `roughnessMin` and `specular` to the
  shader's per-layer uniforms; the shader source writes `SPECULAR` and clamps `ROUGHNESS` by the floor on both paths
  (source audit).
- Suite: the water material's values are unchanged (a golden test).
- Whether the grass looks like grass is a visual judgement: filed as a GitHub issue.
