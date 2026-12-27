# Roadmap history — Phase 318

## Phase 318 — Loose stones and branches by biome, at new spots each time

Owner's playtest, 2026-12-06: stones and branches lie at the same places very often, and the same in every biome.
`LooseItemSlice.item_at(seed, tx, tz)` (`src/world/loose_item_slice.gd` ~180) is a pure hash of the world seed and a
4 m tile: kind, spot and regrowth are fixed, so a taken item comes back at exactly the same spot. Density reads only
the newcomer grounds (`newcomergrounds.tres`: 0.35 inside, 0.02 outside), never the biome. The desert has no trees
(`TREES_BY_BIOME` has no Desert entry, `desert.tres` `treeDensity = 0`).

- Fabric (its own PR first): each biome gets a loose-item table — density per kind (stone, branch, later others) — and
  branches lie only within a radius of a tree (a branch falls from a tree). The desert gets a sparse dry desert tree
  (a new tree species with its placeholder model) and no stones or branches except branches beside dry trees. Bare
  rock biomes favour stones; forests favour branches. The newcomer grounds stay a multiplier, so the tutorial still
  finds both near the spawn.
- Every new player-facing name (the dry tree, any new loose kind) goes through `I18n.content` / `I18n.t` with keys in
  both `en` and `pt_BR` (Phase 267 catalog); the locale check covers them.
- Runtime: the item for a tile reads the biome table and the nearby trees. A taken item regrows at a new spot: the
  regrowth draws a fresh position (and kind) from a per-tile counter kept in the save, so no spot repeats; positions
  are host-chosen and synced as today.
- If initial placement changes world-gen output, bump `TerrainSlice.WORLDGEN_VERSION` and its golden values (loose items
  are not chunk-recorded terrain, so recorded chunks keep their ground).
- Related open issues, folded in when this phase touches the same code: #634 (the taken/regrow state is not saved, so
  every picked item returns at once after a host restart, which this phase's saved per-tile counter replaces; a
  refused pick gives no reason) and the `loose_item_slice.gd` read-budget and redraw items in #801, #789 and #786.

**Fabric half done (this PR).** `fabric/gameplay/loose_items.js` (`LooseItems`: per-biome density and stone/branch weights, branch
radius), validated at load, `tools/check_loose_items.js` with its CI step; the Desert gets `treeDensity` 1 for the sparse dry
tree. Pending (runtime PR): the dry tree species and placeholder model with its `I18n.content` name, the runtime reading the
table and nearby trees, regrowth with a saved per-tile counter, the `WORLDGEN_VERSION` bump if placement changes, and the suite
criteria below.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; a `tools/check_loose_items.js` (with its CI step in `.github/workflows/ci.yml`) proves the
  validator rejects a biome with no loose-item table and a branch weight in a biome with no tree species.
- Suite: over a sample of desert tiles away from dry trees there are no stones or branches; beside a dry tree there are
  branches; in a forest branches outnumber stones and every branch is within the radius of a tree.
- Suite: take an item, let it regrow 20 times: no two regrowths share a spot; the counter survives a save/load.
- Suite: the newcomer grounds still yield at least one stone and one branch within the tutorial's reach of spawn.
  Playtest `gather` and `tutorial` steps stay green.
