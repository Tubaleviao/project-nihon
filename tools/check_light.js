#!/usr/bin/env node
// Phase 350 — proves the light validator rejects bad tables: a light with no radius, a radius over the cap and a
// burning light with no fuel item; the shipped table passes.
//   node tools/check_light.js
'use strict';
const g = require('../fabric/gameplay/lights');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.lightsData();
  const refs = JSON.parse(JSON.stringify(g.lightsRefs()));
  mutate(d, refs);
  const problems = g.lightsProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a light with no radius fails', (d) => { delete d.lights.torch.radius; }, /torch: has no radius/);
expect('a radius over the cap fails', (d) => { d.lights.lantern.radius = 99; }, /lantern: radius 99 is over the cap/);
expect('a burning light with no fuel item fails', (d) => { d.lights.campfire.fuel = {}; }, /campfire: burns but no item fuels it/);
expect('fuel that is not an item fails', (d) => { d.lights.campfire.fuel = { Moonbeam: 1 }; }, /fuel "Moonbeam" is not an item/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all light checks passed');
