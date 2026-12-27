# Roadmap history — Phase 380

## Phase 380 — A forge that looks like a forge

Owner's request, 2026-12-21: the forge looks ugly. Its placeholder (`_forge` in `tools/gen_item_assets.py`) is a
squat box with a stick chimney and three thin beams.

**Done (2026-12-22).** The `forge` archetype is five parts (`hearth`, `hood`, `anvil`, `bellows`, `coal`), used by the
forge, the master forge and the arcane forge. A model with a glowing part has one surface per part, named after it; the
coals burn as embers, or in the fuel's own colour for a magic fuel. Footprint and height are the old model's exactly.

- A new forge model in the same budget style as the other stations: a stone hearth with a rounded firepot and glowing
  coals (an emissive part), a hood and chimney that taper, an anvil beside it and bellows on the side. Same footprint
  and foot height as today, so placement and reach are unchanged.
- If a production model is made for `assets-prod/`, it goes at the same key and the placeholder still ships.

**Acceptance criteria**
- `gen_item_assets.py --check`; suite: the forge model has the hearth, hood, anvil and coal parts, the coal part is
  emissive, its footprint matches the station's, it stays under the tri budget.
- The look is a visual check, filed as an issue (#937).
