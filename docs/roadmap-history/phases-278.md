# Roadmap history — Phase 278

## Phase 278 — Rocks and branches that look like rocks and branches

Owner's playtest, 2026-11-19: loose stones and branches on the ground both look like the same grey box. The cause
is in `src/world/loose_item_slice.gd` (~363–383): every kind shares one `BoxMesh` (0.35×0.18×0.35) in one
MultiMesh, and the per-instance colours (brown, grey) never show because no material sets
`vertex_color_use_as_albedo` (the tree pool does, `src/core/multimesh_pool.gd`). Meshes for both already exist at
`models/items/Branch.glb.raw` and `models/items/LooseStone.glb.raw` and are not used.

- One MultiMesh per loose kind, its mesh taken from the kind's item model (`AssetOverlay.item_model_key`), so a
  branch is a long thin stick and a stone a lump. The box stays only as the fallback when a key fails to load, and
  the fallback gets the vertex-colour material so the two kinds at least differ in colour.
- Each instance gets a yaw and a small scale jitter (0.85–1.15) seeded by its cell, so a field of them does not
  repeat; the jitter is deterministic, so host and client agree, and the pick-up ray still uses the logical
  position.
- Up to three variants per kind (`models/items/<Id>_v<n>.glb.raw`, n = 1..2, optional) are chosen by the same
  seed when present; placeholders for each variant key land with this phase. Art: assets Phase A40.

**Acceptance criteria** (done: `look_at_tile`, `variant_keys`, `loose_mesh` and `redraw` in `src/world/loose_item_slice.gd`, `VARIANT_ITEMS` in `tools/gen_item_assets.py`, `src/tests/suites/loose_item_visual_tests.gd`)
- [x] Suite: the loose-item renderer builds one MultiMesh per kind present, with the kind's model mesh (not a
  `BoxMesh`) when the key loads; with a missing key it falls back to the box and the material has
  `vertex_color_use_as_albedo`; the same cell gives the same yaw, scale and variant on two builds; a variant key
  that is absent is never picked.
- [x] Suite: every loose kind in the fabric has a placeholder model at its key, and every variant key has one.
- [x] Playtest bot `tutorial` step still passes: it picks up a branch and a loose stone (`_pick_loose`), and
  pick-up by aim is unchanged.
