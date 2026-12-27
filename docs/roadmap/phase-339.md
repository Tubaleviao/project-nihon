# Phase 339 — Ruins: small deterministic ruins found in the wild

From the Deferred list (GDVoxelPlayground, evaluated 2026-10): wave function collapse for ruins, CPU-side and
deterministic. The world has terrain, trees, boulders and loose items, but nothing that says someone was here before.
Two PRs: the fabric first, then the runtime.

- Fabric: a `ruin_tile` entity (a 4 m × 4 m × 4 m block pattern from the existing materials, its socket per face, a
  weight) and a `ruin_style` per biome group (tile set, footprint range in tiles, frequency per 1 km cell, minimum
  distance from newcomer grounds and spawn); a chest loot table for ruins in `loot.js`. A validator rule and
  `tools/check_ruins.js` (in CI) reject a tile set with an unmatched socket, a style with no tile set and a frequency
  that would place a ruin inside a newcomer ground.
- Runtime: `src/world/ruin_gen.gd`, a seeded WFC over the footprint (seed from the world seed and the cell, fixed
  iteration cap; a contradiction restarts with the next seed up to a cap, then the cell has no ruin), placed on
  levelled ground beside the cell's chosen point. Ruins are generated only for unrecorded chunks and written as placed
  blocks into the chunk record when the host records the chunk, so the stable-world rule holds; `WORLDGEN_VERSION` is
  bumped with a history line and the golden values updated. One chest per ruin rolls the ruin loot table once, on the
  host, the first time it is opened. Ruin blocks are dismantled like any unowned placed block.
- Creatures never spawn inside a ruin's footprint (the Phase 213 structure-circle rule extended to ruins).

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_ruins.js` passes in CI.
- Suite: the same world seed and cell give the same ruin, block for block, on two runs; a different seed gives a
  different one; every placed tile's sockets match its neighbours'; a contradiction cap leaves the cell empty, not a
  partial ruin.
- Suite: no ruin is placed inside a newcomer ground or at spawn; a recorded chunk never gains or loses a ruin block
  after a `WORLDGEN_VERSION` change (stable-world test).
- Suite (host): a ruin chest rolls its loot once; a second open gets the same contents; creatures do not spawn inside
  a ruin's footprint.
- `_test_worldgen_golden` updated; the headless suite is green on both boot paths.
