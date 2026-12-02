## Phase 304 — The camera never goes into the ground

Owner's playtest, 2026-11-29: after digging a hole and stepping into it, the camera goes below the ground and
shows the underside of the terrain. The third-person camera (`src/player/player_slice.gd` ~887, no `SpringArm3D`)
is kept out of the ground by `_update_camera_clearance` (~432–447): one thin ray from the pivot to the camera on
`TERRAIN_COLLISION_LAYER`, pulling the camera in to the hit minus 0.4 m. A thin ray slips past the edge of a dug
hole, the near plane still clips the wall, and where a dug chunk's collider is not rebuilt yet the ray hits nothing.

- A sphere cast (radius covering the near plane's corners) from the pivot to the wanted camera position replaces
  the ray; the camera stops at the hit, so the near plane never crosses a surface.
- A fallback that does not depend on the collider: the camera point is tested against the voxel field (the chunk's
  solid query, which includes the player's predicted dig from Phase 263). A camera point inside solid ground moves
  in along the arm until it is clear, down to the pivot.
- The pivot itself is kept clear: when the player stands in a narrow pit, the arm shortens toward a first-person
  distance instead of going through the wall. Zooming out is limited the same way.
- Smoothing: the camera moves in at once and eases back out, so it never flickers through a wall.

**Acceptance criteria**
- Suite: with a dug pit (a brush dig, Phase 300) and the player at its bottom, for camera yaws every 15° and
  pitches from −60° to +60°, the computed camera position and its near-plane corners are never inside solid voxels.
- Suite: with the terrain collider removed (a chunk waiting for its rebuild), the fallback still keeps the camera out
  of solid ground.
- Suite: on flat open ground the camera distance is unchanged (no regression to the normal view).

**Implemented** (pure functions in `src/player/camera_clearance.gd`, wiring in `PlayerSlice._update_camera_clearance`): a `SphereShape3D` cast (radius 0.3 m) on the terrain layer replaces the thin ray; the voxel field is read as a fallback (the camera point and six probe points around it, walking out from the pivot in 0.2 m steps, so a chunk without a collider still keeps the camera out of solid ground); the arm never goes below 0.1 m, so a narrow pit gives a first-person view; it moves in at once and eases back out (`CameraClearance.smooth`). Tests: `src/tests/suites/camera_clearance_tests.gd`.
