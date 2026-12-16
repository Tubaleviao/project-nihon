#!/usr/bin/env node
// Phase 332 — proves the writing rules reject a book whose station is not a defined structure, and that the shipped
// Book is written at a placeable writing station with a placement item.
//   node tools/check_writing_station.js
'use strict';
const w = require('../fabric/gameplay/writing');
const st = require('../fabric/gameplay/stations');
const baseRefs = w.writingRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = w.writingData();
  mutate(d);
  const problems = w.writingProblems(d, JSON.parse(JSON.stringify(baseRefs)));
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped writing table is valid', () => {}, null);
expect('a book written at an undefined station fails', (d) => { d.Book.station = 'scriptorium'; }, /Writing\.Book\.station "scriptorium" is not a placeable station type/);
const shipped = w.writingData();
const names = st.stationsData().stations;
const bookStation = shipped.Book.station;
const okStation = bookStation === 'writing station' && names[bookStation] && names[bookStation].placementItem === 'WritingStation';
console.log(`${okStation ? 'ok  ' : 'FAIL'} the book is written at the writing station, which has a placement item`);
if (!okStation) failed++;
const bp = shipped.Book.station !== '';
console.log(`${bp ? 'ok  ' : 'FAIL'} a book is never written anywhere`);
if (!bp) failed++;
if (failed) { console.log(`${failed} check(s) failed`); process.exit(1); }
console.log('all writing station checks passed');
