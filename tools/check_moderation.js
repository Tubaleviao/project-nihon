#!/usr/bin/env node
// Phase 344 — proves the moderation validator rejects bad tables: a duration unit outside the grammar, a zero or
// negative bound, a command with no usage key; the shipped table passes with every key in both locales.
//   node tools/check_moderation.js
'use strict';
const fs = require('fs');
const path = require('path');
const m = require('../fabric/gameplay/moderation');
const { readCatalog } = require('./check_content_locale');
const cat = readCatalog(fs.readFileSync(path.join(__dirname, '..', 'locale', 'ui.csv'), 'utf8'));
const catalogs = {};
for (const l of cat.locales) catalogs[l] = new Set(cat.rows.filter((r) => r.cells[l]).map((r) => r.key));
let failed = 0;
function expect(label, mutate, pattern, texts) {
  const d = m.moderationData();
  if (mutate) mutate(d);
  const problems = m.moderationProblems(d, texts);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid with every text in en and pt_BR', null, null, catalogs);
expect('both locales were read', (d) => { d.commands.kick.usage = 'chat.usage.nope'; }, /chat\.usage\.nope: no pt_BR text/, catalogs);
expect('a duration unit outside the grammar fails', (d) => { d.units.w = 604800; }, /unit w is not in the grammar/);
expect('a zero bound fails', (d) => { d.bounds.maxBans = 0; }, /maxBans must be a whole number above zero/);
expect('a negative bound fails', (d) => { d.bounds.maxLogLines = -5; }, /maxLogLines must be a whole number above zero/);
expect('a command with no usage key fails', (d) => { delete d.commands.ban.usage; }, /command ban has no usage key/);
expect('a missing command fails', (d) => { delete d.commands.unmute; }, /command unmute is missing/);
expect('a message with no key fails', (d) => { d.messages.banned = ''; }, /message banned has no locale key/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all moderation checks passed');
