#!/usr/bin/env node
// Phase 345 — proves the social validator catches bad tables: a zero bound, a letter longer than a chat line and a
// time to live of zero all fail; the shipped table passes.
//   node tools/check_social.js
'use strict';
const s = require('../fabric/gameplay/social');
const refs = s.socialRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = s.socialData();
  mutate(d);
  const problems = s.socialProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}

expect('the shipped table is valid', () => {}, null);
expect('a zero bound fails', (d) => { d.block.maxBlocked = 0; }, /maxBlocked must be a whole number above zero/);
expect('a letter over the chat line limit fails', (d) => { d.letters.maxLength = refs.chatLineLimit + 1; }, /over the chat line limit/);
expect('a time to live of zero fails', (d) => { d.letters.ttlSeconds = 0; }, /ttlSeconds must be a whole number above zero/);

let threw = false;
try { const d = s.socialData(); d.letters.ttlSeconds = 0; s.validateSocial(d, refs); } catch (e) { threw = true; }
console.log(`${threw ? 'ok  ' : 'FAIL'} validateSocial throws on bad data`);
if (!threw) failed++;
process.exit(failed ? 1 : 0);
