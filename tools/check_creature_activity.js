#!/usr/bin/env node
// Phase 348 — proves the creature-activity validator rejects bad tables: an unknown activity, a negative multiplier and
// a curve that is zero at every elevation; the shipped fabric passes.
//   node tools/check_creature_activity.js
'use strict';
const g = require('../fabric/world/creature_activity');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.activityData();
  const refs = JSON.parse(JSON.stringify(g.activityRefs()));
  mutate(d, refs);
  const problems = g.activityProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped fabric is valid', () => {}, null);
expect('an unknown activity fails', (d, r) => { r.creatures.ForestBoar = 'matutinal'; }, /ForestBoar: unknown activity 'matutinal'/);
expect('a negative multiplier fails', (d) => { d.curves.diurnal[0][1] = -0.5; }, /curves.diurnal: a multiplier is negative/);
expect('a curve zero everywhere fails', (d) => { d.curves.nocturnal = [[-90, 0], [90, 0]]; }, /curves.nocturnal is zero at every elevation/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all creature-activity checks passed');
