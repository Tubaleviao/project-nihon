# Roadmap history — Phase 324

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 324 — Creatures stand on the drawn ground ✅ Done

Owner's playtest (2026-12-12): boars seem to hide underground and attack from there. The player sees only the name and
the health bar, not the body, so the attacks look like they come from nowhere.

The game has no burrowing: no creature is meant to go under the ground. The likely cause is a height mismatch. A
creature's height comes from the voxel height at the tile centre (`src/creature/creature_surface.gd`, `_read`) or from
`terrain_slice.get_height_at` (`creature_slice.gd`), while natural ground is drawn by the smooth mesher (Phase 240,
`voxel_smooth.gd`). On a slope or a bump the drawn surface can sit above the tile-centre height, so the body is drawn
inside the ground. Any creature can be affected, not only boars.

The first step is to reproduce it: on the pinned playtest seed, the host logs each creature whose body height is below
the smooth-mesh surface height at its position by more than a tolerance, with the creature, the tile and both heights.
Then the phase fixes the cause:
- A creature's ground height is the drawn surface's height at its exact position (sampled from the same field the
  smooth mesher uses), not the tile-centre voxel height. The host computes it; clients draw the body where the host says.
- The fix covers every creature, on flat ground, slopes and chunk borders, and is shared by the spawn, wander, chase and
  attack paths, so no path keeps the old height.
- If the reproduction shows a different cause (a spawn inside a cave, a stale height after a terrain edit), the PR fixes
  that one and records which it was.

**Acceptance criteria**
- Suite (host): on a sloped tile of the pinned seed, a creature placed there has its body height within the tolerance of
  the smooth-mesh surface height at its position, not the tile-centre height (the regression for this report).
- Suite (host): across a sample of creature positions on flat ground, slopes and chunk borders, no body is below the
  drawn surface by more than the tolerance.
- Suite (host): after a terrain edit under a creature, its height follows the edited surface.
- Suite: source audit: the creature spawn, wander, chase and attack paths read ground height through the one shared
  function.
- Whether creatures look grounded on screen is a visual judgement: filed as #869, not a criterion.

**Implementation notes**
- The reproduction (suite, pinned seed, a hilly chunk near the spawn): two reads put a body below the drawn
  ground. The spawn stood a creature at the generator's height (`TerrainSlice.get_height_at`), which on the sample
  differs from the drawn surface by up to 0.19 m below it (0.30 m above), and an idle creature kept it until its
  first step. Every step then stood it at the column top at its tile's centre, which on a slope is under the drawn
  surface over the uphill half of the tile (up to 0.13 m on that chunk, 41 of 360 sampled positions past the 0.05 m
  tolerance). These two explain the report; a stale height after a terrain edit is covered as well (below).
- `GroundPatch` (`src/terrain/ground_patch.gd`) meshes an 8 × 8-tile block, plus a one-tile margin, with the smooth
  mesher itself (`VoxelSmooth.mesh_patch`, positions only, the padding read from the same runs), so its triangles are
  the ones a full-detail chunk draws there (the suite compares them with the chunk build), and reads the highest one
  under the point. Past the reach ring the ground is drawn coarse or by the LOD rings, which only approximate it, so a
  far creature can still look a little off that ground (part of the visual check, #869).
  It needs no scene, so a dedicated host computes it; clients keep the y the host sends.
- `CreatureSurface.ground_at` is the one read: `set_instance_pos` (wander, chase, flee, companion, attack knockback,
  mount) and the spawn (`spawn_ground`, the generator's height only while no voxel ground exists) call it. A
  creature prespawned before its chunk was built is stood on the ground when it is (`restand_chunk`). A tile under a
  placed block stands on the block's top. Blocks are cached (least recently used dropped first), stamped with the
  edit and build revisions of the chunks their patch reads; a block costs a few ms of GDScript once. The path's step
  checks keep the column tops.
- On a block change the host stands every live creature within 3 tiles of the edit on the new surface.
- The playtest bot's fight step logs each creature below the drawn ground by more than the tolerance
  (`CreatureSurface.log_sunk`) and counts them in its line (report only).
