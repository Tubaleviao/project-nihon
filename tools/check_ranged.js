#!/usr/bin/env node
// Phase 343 — proves the ranged validator catches bad tables: a bow with a zero speed, a range past the host's
// interest radius and a missing Archery XP row all fail; the shipped table passes.
//   node tools/check_ranged.js
'use strict';
const r = require('../fabric/gameplay/ranged');
const refs = r.rangedRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = r.rangedData();
  mutate(d);
  const problems = r.rangedProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}

expect('the shipped table is valid', () => {}, null);
expect('a bow with a zero speed fails', (d) => { d.bows.AethermiteBow.speedMps = 0; }, /speedMps must be above zero/);
expect('a range past the interest radius fails', (d) => { d.bows.AethermiteBow.rangeM = refs.interestRadius + 1; }, /past the host's interest radius/);
expect('a missing XP row fails', (d) => { delete d.xp; }, /Ranged\.xp is missing/);
expect('a bow with no row fails', (d) => { delete d.bows.AethermiteBow; }, /a bow with no ranged row/);

let threw = false;
try { const d = r.rangedData(); delete d.xp; r.validateRanged(d, refs); } catch (e) { threw = true; }
console.log(`${threw ? 'ok  ' : 'FAIL'} validateRanged throws on bad data`);
if (!threw) failed++;
process.exit(failed ? 1 : 0);
