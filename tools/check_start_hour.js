#!/usr/bin/env node
// Phase 307 — proves the start-hour validator rejects an hour outside 0–24.
//   node tools/check_start_hour.js
'use strict';
const { startHourProblems } = require('../fabric/world/world_start');
const { shippedWorld } = require('../fabric/world/hydrology');

let failed = 0;
function expect(label, problems, pattern) {
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
const good = shippedWorld();
const with_ = (h) => startHourProblems({ ...good, startHour: h });
expect('the shipped fabric is valid', startHourProblems(good), null);
expect('the shipped start is in the morning', good.startHour >= 5 && good.startHour <= 10 ? [] : ['not morning'], null);
expect('hour 0 is valid', with_(0), null);
expect('a negative hour fails', with_(-1), /startHour/);
expect('hour 24 fails', with_(24), /startHour/);
expect('hour 30 fails', with_(30), /startHour/);
expect('a string fails', with_('7'), /startHour/);
expect('NaN fails', with_(NaN), /startHour/);
process.exit(failed ? 1 : 0);
