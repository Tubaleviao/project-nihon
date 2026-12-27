# Roadmap history — Phase 366

## Phase 366 — Placed stations with a look of their own

Owner's request, 2026-12-18: placed benches are coloured squares.

- A placed station is drawn with its placement item's model (`AssetOverlay.item_model_key`, the model the hotbar
  carries), full size, foot on the ground; the placement ghost has the same shape. The coloured box stays for a type
  without a model and on the headless server.
- Each crafting station gets an archetype of its own in the fabric (`workbench`, `forge`, `desk`, `masonry`,
  `alchemy`, `workshop`) and its placeholder model and icon from `tools/gen_item_assets.py`; the carpentry bench,
  masonry bench, writing station, alchemy bench and void-shielded workshop no longer share the chest's shape, nor
  the forges the hearth's.

**Acceptance criteria**
- Suite: every crafting station type placed draws a model under its marker, none a box, no two the same, foot at the
  marker's floor; the ghost has the bench's shape; a slice without visuals keeps the box.
- `npm run validate`, `check-drift`, `gen_item_assets.py --check`.
- The look is a visual check (owner playtest).

**Done (2026-12-18).**
