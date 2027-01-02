#!/usr/bin/env node
// Phase 351 — proves the sign validator catches bad tables: a limit of zero and a limit above a book's page fail;
// the shipped table passes.
//   node tools/check_signs.js
'use strict';
const s = require('../fabric/gameplay/signs');
const refs = s.signsRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = s.signsData();
  mutate(d);
  const problems = s.signsProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}

expect('the shipped table is valid', () => {}, null);
expect('a limit of zero lines fails', (d) => { d.maxLines = 0; }, /maxLines must be a whole number above zero/);
expect('a limit of zero characters fails', (d) => { d.maxCharsPerLine = 0; }, /maxCharsPerLine must be a whole number above zero/);
expect('more lines than a book page fails', (d) => { d.maxLines = refs.bookPage.lines + 1; }, /over a book's/);
expect('a longer line than a book page fails', (d) => { d.maxCharsPerLine = refs.bookPage.charsPerLine + 1; }, /over a book's/);
expect('a station type that cannot be placed fails', (d) => { d.stationType = 'billboard'; }, /not a placeable station type/);

let threw = false;
try { const d = s.signsData(); d.maxLines = 0; s.validateSigns(d, refs); } catch (e) { threw = true; }
console.log(`${threw ? 'ok  ' : 'FAIL'} validateSigns throws on bad data`);
if (!threw) failed++;
process.exit(failed ? 1 : 0);
