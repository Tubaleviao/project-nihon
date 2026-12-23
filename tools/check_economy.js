#!/usr/bin/env node
// Phase 390 — proves the economy validator rejects a missing, unbounded or unknown cap, and that the shipped numbers pass.
//   node tools/check_economy.js
'use strict';
const economy = require('../fabric/gameplay/economy');

let failed = 0;
function expect(label, mutate, pattern) {
  const e = {
    MarketSystem: { fields: { maxListingsPerSeller: { ...economy.MarketSystem.fields.maxListingsPerSeller } } },
    GovernanceSystem: { fields: { limits: { defaultValue: { ...economy.GovernanceSystem.fields.limits.defaultValue } } } },
  };
  if (mutate) mutate(e.MarketSystem.fields, e.GovernanceSystem.fields.limits.defaultValue);
  const problems = economy.economyProblems(e);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped caps pass', null, null);
expect('no seller cap fails', (m) => { delete m.maxListingsPerSeller; }, /maxListingsPerSeller/);
expect('a zero seller cap fails', (m) => { m.maxListingsPerSeller.defaultValue = 0; }, /maxListingsPerSeller/);
expect('a missing proposal cap fails', (m, l) => { delete l.open; }, /limits\.open must/);
expect('an unbounded log fails', (m, l) => { l.decisionsKept = 1e9; }, /decisionsKept/);
expect('a fractional cap fails', (m, l) => { l.closedKept = 1.5; }, /closedKept/);
expect('an unknown limit fails', (m, l) => { l.votes = 3; }, /votes is unknown/);
expect('more per author than in all fails', (m, l) => { l.openPerAuthor = 90; }, /openPerAuthor is over/);
if (failed) { console.error(`${failed} economy check(s) failed`); process.exit(1); }
console.log('all economy checks passed');
