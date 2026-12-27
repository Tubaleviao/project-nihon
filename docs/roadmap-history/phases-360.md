# Roadmap history — Phase 360

## Phase 360 — Bigger ferrita boulders, and stone boulders that look different

Owner's playtest, 2026-12-17: ferrita boulders could be bigger, and there should be plain stone boulders too, each
looking different from the other. Boulders come from `src/terrain/boulders_rules.gd` (Phase 303: size, radius,
`height = size * 0.6`, material ore or the biome's host rock).

- Ferrita boulders get a larger size range, set in the `Boulders` fabric table (per material), not in code.
- Stone boulders are a material of their own in the scatter, with their own share per biome, and give stone when
  mined.
- The two look different at a glance: their own terrain material layers (colour and texture; ferrita keeps its ore
  look, stone is plain grey rock) and a different shape (stone rounder, ferrita blockier or more jagged), seeded so
  the host and client agree.
- The newcomer minimum (`newcomer`: minCount, minOreCount) keeps at least the same ferrita near the spawn.

**Acceptance criteria**
- Suite: the scatter's ferrita boulders fall in the new fabric size range; stone boulders appear at their share and
  are laid with the stone material; the same seed gives the same boulders on two builds.
- Suite: the newcomer minimum still holds; mining a stone boulder gives stone and a ferrita one gives ferrita.
- The look is a visual check, filed as an issue (#916).

**Done (2026-12-18).** The `Boulders` table has two `kinds`, each with its size range (diameter), `heightRatio`,
`shape` and `jagSteps`: `ore` (Ferrite, 1.4–2.5 m, `blocky`, jag 1) and `stone` (0.5–1.5 m, `round`), each shape's footprint reach in `shapeReach`; each biome row
gives `oreShare` and `stoneShare` (summing to 1), and the per-biome size fields are gone. The validator refuses a missing
or unknown kind, two kinds of one shape, shares not summing to 1, a footprint reach or tallest top over the dig brush
radius cap, and a host stone or ore no terrain material `fills` (`tools/check_boulders.js`). Stone boulders are the row's `host` stone (`BouldersRules.stone_material`: Ashite,
Lumenfite in the twilight grove): before, the scatter took `OreField.host_material`, Ferrite in most biomes, so almost
every boulder was ore. `BouldersRules.profile_steps` lays a round dome for stone and, for ore, a squarish superellipse
turned by the boulder's seed with a flat top jagged per tile by an integer mix of seed and tile, so every build lays the
same rock; `reach` widens the lay box and the spacing for the blocky corners. Terrain materials gained `fills` (block
materials whose natural-ground fill they draw): `TerrainRock` fills Ashite and Lumenfite (a stone boulder was drawn as
dug soil before), and the new layer 7 `TerrainOre` (rust-tinted rock maps, `assets/textures/terrain/ferrite_*`, credited
in `assets/README.md`) fills Ferrite; `TerrainWeights.fill_layer` reads them, while dug pits keep `material_layer`
(the layer is not named `TerrainFerrite`, which would turn every Ferrite-host pit rust-brown). Footsteps on it are stone.
The newcomer ring keeps `minOreCount` Ferrite. Checks: `boulders` suite (kind sizes, stone share and material, the two
fill layers, the two shapes, two builds from one seed lay equal edits, the newcomer minimum, mining yields),
`tools/check_boulders.js`, `tools/check_terrain_materials.js`.
