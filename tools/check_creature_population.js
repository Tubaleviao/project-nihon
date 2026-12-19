#!/usr/bin/env node
// Phase 361 — proves the creature-population validator rejects bad tables: a species whose spawn chance is back
// above the ceiling, chances and densities out of 0..1, a bad pack size, a tiny cap; the shipped fabric passes.
//   node tools/check_creature_population.js
'use strict';
const g = require('../fabric/world/creature_population');
let failed = 0;
const species = Object.keys(g.creaturePopulationRefs().creatures).length;
if (species < 10) { console.log(`FAIL only ${species} creatures carry spawn fields`); failed++; }
function expect(label, mutate, pattern) {
  const d = g.creaturePopulationData();
  const refs = JSON.parse(JSON.stringify(g.creaturePopulationRefs()));
  mutate(d, refs);
  const problems = g.creaturePopulationProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped fabric is valid', () => {}, null);
expect('a chance back at 0.6 fails', (d, r) => { r.creatures.ForestBoar.chance = 0.6; }, /ForestBoar: spawnChance 0.6 is above maxSpawnChance/);
expect('a creature with no spawnChance fails', (d, r) => { r.creatures.SteppeBison.chance = NaN; }, /SteppeBison: has no spawnChance/);
expect('a zero chance fails', (d, r) => { r.creatures.ForestBoar.chance = 0; }, /ForestBoar: spawnChance 0 must be in/);
expect('a density above 1 fails', (d, r) => { r.creatures.LavaSlug.density = 1.5; }, /LavaSlug: spawnDensity 1.5/);
expect('a fractional pack fails', (d, r) => { r.creatures.GraywolfPack.count = 1.5; }, /GraywolfPack: spawnCount 1.5/);
expect('no creatures fails', (d, r) => { r.creatures = {}; }, /no creature has spawn fields/);
expect('a tiny cap fails', (d) => { d.populationCap = 4; }, /populationCap must be/);
expect('a fractional cap fails', (d) => { d.populationCap = 100.5; }, /populationCap must be/);
expect('a ceiling above 1 fails', (d) => { d.maxSpawnChance = 2; }, /maxSpawnChance must be/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all creature-population checks passed');
