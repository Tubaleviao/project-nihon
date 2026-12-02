## Phase 305 — Trees, branches and rocks sit on the ground they are drawn on

Owner's playtest, 2026-11-29 (screenshot: a trunk ending in mid-air, a branch above the grass, a slab over the
character's head): trees, loose branches and stones float. Their height comes from the analytic generator
(`TerrainSlice.get_height_at` → `_height_at`, `src/terrain/terrain_slice.gd` ~414): trees once at spawn
(`src/world/tree_slice.gd` ~1283), loose items at each redraw (`src/world/loose_item_slice.gd` ~68, drawn at
+0.09 m, ~448). The drawn ground is the smooth surface-nets mesh (Phase 240) and, past the window, the coarser LOD
meshes (Phase 243). Neither matches the analytic height exactly, and nothing re-places an object when its chunk is
rebuilt at another detail level.

- One helper, shared with Phase 247's ground cover: the height and normal of the drawn surface under (x, z), from the
  chunk's built mesh (the triangle under that point). Trees, loose items and Phase 303's boulders use it.
- An object is drawn when its chunk's mesh exists, at that mesh's height (minus a small sink for a trunk base, so a
  slope never shows a gap under the uphill side), and is re-placed when that chunk is rebuilt or changes detail
  level, including the LOD cross-fade (Phase 243): during the fade it follows the level being faded in.
- Logical positions do not change: the host's records, the pick-up ray and the felling checks keep the logical
  position; only the drawn transform moves. Host and client therefore still agree.
- A tree whose ground is dug out from under it (Phase 300) follows the new surface or falls (Phase 282); it never
  hangs in the air.

**Acceptance criteria**
- Suite: for a sample of trees, loose items and boulders on generated chunks, the drawn base is within 0.05 m of the
  built mesh's surface under it, at full detail and at each LOD level.
- Suite: rebuilding a chunk at another detail level re-places its objects (their drawn heights match the new mesh);
  their logical positions are unchanged.
- Suite: digging the ground under a tree leaves no drawn trunk base more than 0.05 m above the surface.
- The playtest `walk` and `stream` steps meet their budgets.

**Implemented** (`src/terrain/surface_probe.gd`: the triangle under (x, z), with a 4 m grid index; `ChunkSurface` keeps its built triangles and joins the `drawn_ground` group; `src/terrain/drawn_ground.gd`: the newest covering surface's height, with the scene offset undone; `src/world/tree_ground.gd`: a tree's drawn transform sits 0.03 m under the drawn surface, re-placed on the new `GameBus.ground_drawn` signal that `voxel_build.gd` and `lod_terrain.gd` emit when a surface is attached; loose items draw through the same height). Logical positions are untouched. Where two surfaces cover a point (a cross-fade), the newer one, the level being faded in, wins. Boulders (Phase 303) are voxel ground, not objects, so they are drawn on the mesh already. Ground cover (Phase 247) still reads its own build's arrays. The `walk` and `stream` playtest budgets are gated by CI's playtest run. Tests: `src/tests/suites/surface_probe_tests.gd`.
