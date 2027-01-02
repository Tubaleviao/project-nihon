#!/usr/bin/env node
// Phase 352 — proves the husbandry validator rejects bad tables: a block on an untameable creature, a produce item that
// does not exist and an interval of zero; the shipped fabric passes.
//   node tools/check_husbandry.js
'use strict';
const g = require('../fabric/gameplay/husbandry');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.husbandryData();
  const refs = g.husbandryRefs();
  mutate(d, refs);
  const problems = g.husbandryProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped fabric is valid', () => {}, null);
expect('husbandry on an untameable creature fails', (d, r) => { r.creatures.ForestBoar.tame = null; }, /ForestBoar: has husbandry but cannot be tamed/);
expect('a produce item that does not exist fails', (d, r) => { r.creatures.SteppeBison.husbandry.produce[0].item = 'Moonmilk'; }, /SteppeBison: "Moonmilk" is not an item/);
expect('an interval of zero fails', (d, r) => { r.creatures.RidgeHawk.husbandry.intervalHours = 0; }, /RidgeHawk: intervalHours must be above 0/);
expect('a cap of zero fails', (d) => { d.total = 0; }, /total must be an integer/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all husbandry checks passed');
