#!/usr/bin/env node
// Phase 307 — proves the validator rejects a start hour outside 0-24 and that the shipped fabric passes.
//   node tools/check_start_hour.js
'use strict';
const { startHourProblems, shippedWorld } = require('../fabric/world/hydrology');

let failed = 0;
function expect(label, problems, pattern) {
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' - ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
const good = shippedWorld();
const with_ = (o) => startHourProblems({ ...good, ...o });

expect('the shipped fabric is valid', startHourProblems(good), null);
expect('the shipped start is in the morning', good.startHour >= 5 && good.startHour <= 10 ? [] : ['not morning'], null);
expect('hour 0 passes', with_({ startHour: 0 }), null);
expect('a negative hour fails', with_({ startHour: -1 }), /startHour/);
expect('hour 24 fails', with_({ startHour: 24 }), /startHour/);
expect('an hour above 24 fails', with_({ startHour: 30 }), /startHour/);
expect('a missing hour fails', with_({ startHour: undefined }), /startHour/);
expect('a string hour fails', with_({ startHour: '7' }), /startHour/);

process.exit(failed ? 1 : 0);
