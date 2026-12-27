# Roadmap history — Phase 370

## Phase 370 — A shovel digs a handful, not a cartload

Owner's playtest, 2026-12-21: each stone-shovel dig gives so much soil that the pack is full after one or two digs
and the soil must be dropped before digging on. The shovel brush is a 0.75 m sphere (`fabric/gameplay/dig_brushes.js`,
`byCategory.shovel`, +0.05 m per Mining tier to 1.5 m) and the yield is its volume over `unitVolume` 0.03125 m³
(`VoxelDig.yield_of`): about 56 Soil a dig. Soil weighs 1.5 kg an item (its `density`,
`fabric/world/materials/soils.js`) and a fresh pack carries 40 kg (`carryCapacityKg`, base strength,
`fabric/gameplay/attributes.js`), so a fresh pack holds about 26 Soil.

**Done.** Every soil-family material (Soil, Sand, Grass, Snow…) has a `unitVolume` override of 1.5 m³ in `fabric/gameplay/dig_brushes.js`: a stone shovel's novice dig in flat ground cuts 1.66 m³ and gives 1 item, a 1.5 m brush about 9. (1.5 rather than the brush's whole 1.77 m³, because the cut rounds to 53 of its 56 slabs and a dig would often have given nothing.) Rock and ore keep the slab. The hole keeps its size. `maxItemsPerDig` caps what one dig gives per tool category, at the brush's own radius and at `radiusCap`, and the validator fails a table past it.

- Placing a soil slab costs its share of an item (`VoxelDig.place_cost`, 48 slabs an item) and taking one back returns the same share (`bank_plan`), through the player's saved dig remainder, so a volume dug, filled, placed or dismantled always counts the same.
- Skill XP and research points stay per slab of ground worked (`slabs_worked`: the slabs cut, never the items banked), so digging teaches what it did and a remainder pays none out twice.
- A broken item stays placeable: the hotbar box, R and prediction count its remaining slabs (`loose_credit`; the host sends them to the owner alone, `dig_credit_synced`).
- Tests in `dig_brush_tests.gd` (one dig gives the target, 20 digs fit a 40 kg pack, rock unchanged, slab cost and return) and `tools/check_dig_brush.js` (a table over the cap).

- Soil, sand and other loose ground give far fewer items per dig: a per-material `unitVolume` override in the fabric
  (`overrides.Soil` and the other soils) sized so a stone shovel's tier-0 dig gives 1 item (`unitVolume` about the
  0.75 m brush's volume, 1.75 m³), so a fresh 40 kg pack takes about 26 digs and the 1.5 m brush gives about 8. The hole dug keeps its size; only the items change. Stone and ore yields are unchanged.
- The validator caps the items a single dig of each tool category at tier 0 and at its max radius can give
  (`tools/check_dig_brushes.js` or the existing brushes check), so a later radius change cannot flood the pack again.
- Building with soil still works: a soil block placed costs the fabric's amount, rebalanced to the new unit.

**Acceptance criteria**
- `npm run validate`, `check-drift`; the brushes validator rejects a shovel dig above the cap.
- Suite: a stone-shovel dig in soil yields the fabric's target count (±1); 20 tier-0 digs fit a fresh pack at base
  strength (40 kg, Soil at 1.5 kg); a pick dig in rock yields what it did before.
