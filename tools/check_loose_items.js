#!/usr/bin/env node
// Phase 318 — proves the loose-items validator rejects bad tables: a biome with no table, a branch weight in a
// biome with no trees, and more; the shipped fabric passes.
//   node tools/check_loose_items.js
'use strict';
const g = require('../fabric/gameplay/loose_items');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.looseItemsData();
  const refs = JSON.parse(JSON.stringify(g.looseItemsRefs()));
  mutate(d, refs);
  const problems = g.looseItemsProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped fabric is valid', () => {}, null);
expect('a biome with no table fails', (d) => { delete d.biomes.Taiga; }, /Taiga has no loose-item table/);
expect('a branch weight in a biome with no trees fails', (d) => { d.biomes.Tundra.branch = 0.5; }, /Tundra: branch weight 0.5 in a biome with no tree species/);
expect('an unknown biome fails', (d) => { d.biomes.Nowhere = { density: 0, stone: 0, branch: 0 }; }, /Nowhere is not a biome/);
expect('a density above 1 fails', (d) => { d.biomes.Beach.density = 2; }, /Beach: density must be/);
expect('a negative weight fails', (d) => { d.biomes.Beach.stone = -1; }, /Beach: stone weight/);
expect('density with no weight fails', (d) => { d.biomes.Beach.stone = 0; }, /every weight is 0/);
expect('a scale of 0 fails', (d) => { d.scale.LooseStone = 0; }, /scale.LooseStone/);
expect('a missing kind scale fails', (d) => { delete d.scale.Branch; }, /scale.Branch/);
expect('a zero branch radius fails', (d) => { d.branchRadiusMetres = 0; }, /branchRadiusMetres/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all loose-items checks passed');
