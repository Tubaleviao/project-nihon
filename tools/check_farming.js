#!/usr/bin/env node
// Phase 338 — proves the farming validator rejects bad tables: a crop with no biome, a seed with no source where its crop
// grows, a stage length of zero; the shipped table passes.
//   node tools/check_farming.js
'use strict';
const f = require('../fabric/gameplay/farming');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = f.farmingData();
  const refs = JSON.parse(JSON.stringify(f.farmingRefs()));
  if (mutate) mutate(d, refs);
  const problems = f.farmingProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', null, null);
expect('a crop with no biome fails', (d) => { d.crops.Sunwheat.biomes = []; }, /Sunwheat has no biome/);
expect('an unknown biome fails', (d) => { d.crops.Sunwheat.biomes.push('Moon'); }, /Moon is not a biome/);
expect('a seed with no source fails', (d, r) => { for (const b in r.wild) r.wild[b] = r.wild[b].filter((s) => s.item !== 'DuskbeanSeeds'); }, /DuskbeanSeeds has no source/);
expect('a seed found only where its crop does not grow fails', (d) => { d.crops.Duskbean.biomes = ['Tundra']; }, /DuskbeanSeeds has no source in a biome that grows it/);
expect('a stage length of zero fails', (d) => { d.crops.Marrowroot.stageDays = 0; }, /Marrowroot: stageDays must be above 0/);
expect('a crop with one stage fails', (d) => { d.crops.Marrowroot.stages = ['ripe']; }, /at least two different names/);
expect('produce that is not food fails', (d, r) => { r.edible = []; }, /Sunwheat is not food/);
expect('a soil a hoe cannot work fails', (d) => { d.tillable = ['Soil']; }, /soil Grass cannot be tilled/);
expect('tilling with bare hands fails', (d, r) => { r.works.till.bareHands = true; }, /must need the hoe category/);
expect('two crops from one seed fail', (d) => { d.crops.Duskbean.seed = 'SunwheatSeeds'; }, /already grows Sunwheat/);
expect('a zero yield fails', (d) => { d.crops.Sunwheat.yield = [0, 2]; }, /yield must be integers/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all farming checks passed');
