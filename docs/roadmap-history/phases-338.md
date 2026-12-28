# Phase 338 — Farming: tilled soil, seeds and a harvest

**Done (2026-12-28).** `Crops` (`fabric/gameplay/farming.js`, checked by `tools/check_farming.js` in CI) and
`FarmingRules` / `FarmingSlice` / `FarmingWiring` / `FarmingView` in `src/world/`. Shipped as one PR, not two. Tilled
spots and crops are the world record's `crops` key, written in the same save transaction as the regions (not inside a
region's chunk entries), at most 64 spots a player and 4,096 a world; a spot left untended for 60 in-game days goes back
to ground. Tilling changes no terrain, so a chunk record never changes; a dig, fill or block on a spot removes it. On
land no clan holds, anyone may harvest a ripe crop. A spot must be level within 0.25 m and out of the water, on the
surface the farmer stands on (a floor under a roof), and its cell is canonical across the world seam.

Deferred since 2026-11-14 ("Fishing and Farming join with their systems"); Fishing joined in Phase 322 and
`gathering.js` still says "Farming joins with its system". Two PRs, like Phase 322 was planned: the fabric first,
then the runtime.

- Fabric: a `hoe` equipment category (one hand, the hand slot of Phase 315) and a `till` work in `WORK_TRAITS`; a hoe
  recipe at the early tier; a `crop` entity (seed item, produce item, growth stages, stage length in in-game days from
  the world clock of Phase 54, the biomes and soil materials it grows in); three starting crops whose seeds come from
  wild plants (a seed drop in the loose items or harvest tables of the biomes that grow them); produce edible or
  cookable through the existing food rules; a `Farming` gathering skill with its XP curve and tier bonus (`yield`);
  work times and sound events. A validator rule and `tools/check_farming.js` (with its CI step) reject a crop with no
  biome, a seed with no source and a stage length of zero.
- Runtime: with a hoe in the hand, E on soil in reach tills it (host-validated: soil material per the fabric, not
  claimed by another clan, reach, the hoe held; an edit like a dig, so it follows the stable-world rule); with a seed
  in the hand, E on tilled soil plants it. The host advances growth from the world clock (no per-frame work: a stage
  is computed from the planting time), syncs the stage to peers in range, and saves crops with the region store.
  A ripe crop harvested with E yields produce and seeds rolled with the Farming tier and grants XP through
  `WorkSkills.grant`. Placeholder meshes per stage in `assets/` (the placeholder rule).
- The tutorial gains no step; every name and toast is a content or UI key in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_farming.js` passes in CI.
- Suite (host): tilling with a hoe on soil in reach succeeds; without a hoe, on rock, on another clan's ground, out of
  reach or over the rate limit it is refused with a reason key.
- Suite (host): a planted seed reaches each stage at the in-game time the fabric gives (clock injected) and a save and
  load keeps the stage; harvesting an unripe crop is refused; a ripe one yields produce, seeds and Farming XP, and a
  higher tier raises the expected yield (seeded rolls); `WorkSkills.UNWIRED` stays empty.
- Suite: every crop's stage meshes have placeholders at their keys (asset audit).
- Net harness step: a client tills, plants, the host clock is advanced, and the client harvests the produce into its pack.
- The headless suite is green on both boot paths.
