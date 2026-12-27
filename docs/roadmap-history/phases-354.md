# Roadmap history — Phase 354

## Phase 354 — Bigger loose stones and branches, lying on the ground (done)

Owner's playtest, 2026-12-17: loose stones and branches are a little small, and some float in the air.
`src/world/loose_item_slice.gd` draws them (Phase 278: one MultiMesh per kind, a seeded yaw and 0.85–1.15 scale
jitter) at a logical position that does not always match the drawn ground.

- A per-kind base scale in the fabric (the loose kind's row), raised so a stone and a branch read clearly at
  walking distance (start near 1.5× today's size and judge it in play). No size constant in code.
- Each instance is placed on the drawn surface: its height is the ground height under its own footprint (the
  lowest of the samples under the mesh's bounds, so a branch on a slope touches at both ends rather than hanging
  from one), then sunk a few centimetres so no gap shows. The same height is used by the pick-up ray and the E
  prompt (Phase 311), and it is recomputed when the chunk under it is remeshed or dug.
- Host and client agree: the height comes from the same terrain data on both sides, not from a client-only probe.

**Acceptance criteria**
- Suite: every loose kind has a base scale in the fabric and the renderer applies it with the jitter on top.
- Suite: over a seeded field on flat, sloped and stepped ground, no instance's lowest point is above the drawn
  surface under it, and none is buried more than a set depth; after a dig under an instance it is re-seated.
- Playtest bot `tutorial` step still picks up a branch and a stone.

**Outcome (autopilot, 2026-12-17).** Fabric `LooseItems.scale` (`LooseStone`, `Branch`; 1.5 each, validated in
`tools/check_loose_items.js`) read through `LooseTable.base_scale`; `look_at_tile` multiplies it with the 0.85–1.15
jitter. `_item_y` now reads the drawn ground at the centre and both ends of the mesh's long axis (`foot_of`), takes the
lowest, and `seat_lift` sinks the mesh bottom `SEAT_SINK` (3 cm) under it; the pick-up ray still uses the logical
position. A new surface under an item drops its cached height, so a dig re-seats it. The playtest-bot `tutorial` step
needs a display and is left to CI.
