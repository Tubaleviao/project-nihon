#!/usr/bin/env node
// Phase 393: a playtest budget changes only with a recorded cause. Every number of docs/perf/playtest-budget.json
// has a `history` list of { date, key, to, cause }; the last entry of a number is its value today, or null once it is gone.
// A step the runner's scale applies to is `calibration.steps.<step>`, 1.
//   node tools/check_budget_history.js                check the file, then prove the check rejects bad ones
//   node tools/check_budget_history.js --base <file>  also: <file>'s history (the pull request's base) is kept as it was
const fs = require('fs');
const path = require('path');

const FILE = path.join(__dirname, '..', 'docs', 'perf', 'playtest-budget.json');
const MIN_CAUSE = 20; // characters: "noise" is not a cause

// Every number that decides a verdict, by dotted name.
function tracked(b) {
  const out = {};
  for (const [k, v] of Object.entries(b)) if (typeof v === 'number') out[k] = v;
  for (const [k, v] of Object.entries((b.edit_visible || {}).frames || {})) out[`edit_visible.${k}`] = v;
  if (b.edit_visible) out['edit_visible.target_fps'] = b.edit_visible.target_fps;
  for (const k of ['version', 'reference_ms', 'min_scale', 'max_scale']) out[`calibration.${k}`] = (b.calibration || {})[k];
  for (const k of (b.calibration || {}).steps || []) out[`calibration.steps.${k}`] = 1;
  return out;
}

function check(b, base) {
  const errors = [];
  const history = Array.isArray(b.history) ? b.history : [];
  if (!history.length) errors.push('no history');
  const last = {};
  const lastAt = {};
  let date = '';
  history.forEach((e, i) => {
    const at = `history[${i}] (${e.key})`;
    if (!/^\d{4}-\d{2}-\d{2}$/.test(e.date || '')) errors.push(`${at}: no date`);
    else if (e.date < date) errors.push(`${at}: older than the entry before it`);
    else date = e.date;
    if (typeof e.to !== 'number' && e.to !== null) errors.push(`${at}: "to" is not a number or null`);
    if (typeof e.cause !== 'string' || e.cause.trim().length < MIN_CAUSE) errors.push(`${at}: no cause`);
    last[e.key] = e.to;
    lastAt[e.key] = i;
  });
  const now = tracked(b);
  for (const [k, v] of Object.entries(now)) {
    if (typeof v !== 'number') errors.push(`${k}: missing`);
    else if (last[k] !== v) errors.push(`${k} is ${v} but its history ends at ${last[k]}: add an entry with the cause`);
  }
  for (const [k, v] of Object.entries(last)) {
    if (v !== null && !(k in now)) errors.push(`${k} is gone or not a number but its history ends at ${v}: add an entry with "to": null and the cause`);
  }
  // Another workload takes another time: its reference is measured again, even when the number comes out the same.
  if (lastAt['calibration.version'] > lastAt['calibration.reference_ms']) {
    errors.push('calibration.version changed after calibration.reference_ms was measured: measure it again and add its entry');
  }
  if (base && Array.isArray(base.history)) {
    base.history.forEach((e, i) => {
      if (JSON.stringify(history[i]) !== JSON.stringify(e)) errors.push(`history[${i}] (${e.key}) was changed: entries are only added`);
    });
  }
  return errors;
}

function selfTest() {
  const cause = 'PR #1: the walk step draws more creatures';
  const good = () => ({
    walk: 18,
    calibration: { version: 1, reference_ms: 4, min_scale: 1, max_scale: 2, steps: ['walk'] },
    edit_visible: { target_fps: 60, frames: { mine: 2 } },
    history: [['walk', 16], ['walk', 18], ['edit_visible.mine', 2], ['calibration.version', 1], ['calibration.reference_ms', 4],
      ['calibration.min_scale', 1], ['calibration.max_scale', 2], ['edit_visible.target_fps', 60], ['calibration.steps.walk', 1]].map(([key, to]) => ({ date: '2026-01-02', key, to, cause })),
  });
  const cases = [
    ['a recorded budget', () => {}, null],
    ['a raise with no entry', b => { b.walk = 20; }, /walk is 20/],
    ['a raise with an empty cause', b => { b.walk = 20; b.history.push({ date: '2026-01-03', key: 'walk', to: 20, cause: '' }); }, /no cause/],
    ['a raise with a cause', b => { b.walk = 20; b.history.push({ date: '2026-01-03', key: 'walk', to: 20, cause }); }, null],
    ['a raise written over the last entry', b => { b.walk = 20; b.history[1].to = 20; }, /only added/],
    ['a lower reference, which raises every limit', b => { b.calibration.reference_ms = 2; }, /reference_ms is 2/],
    ['another workload with no entry', b => { b.calibration.version = 2; }, /version is 2/],
    ['another workload on the old reference', b => { b.calibration.version = 2; b.history.push({ date: '2026-01-03', key: 'calibration.version', to: 2, cause }); }, /measure it again/],
    ['another workload with its reference measured', b => {
      b.calibration.version = 2;
      b.calibration.reference_ms = 8;
      b.history.push({ date: '2026-01-03', key: 'calibration.version', to: 2, cause }, { date: '2026-01-03', key: 'calibration.reference_ms', to: 8, cause });
    }, null],
    ['a looser edit target', b => { b.edit_visible.frames.mine = 9; }, /edit_visible\.mine is 9/],
    ['a new step with no entry', b => { b.gather = 5; }, /gather is 5/],
    ['a budget removed with no entry', b => { delete b.walk; }, /walk is gone/],
    ['a budget turned into text', b => { b.walk = '18'; }, /walk is gone/],
    ['a budget removed with a cause', b => { delete b.walk; b.history.push({ date: '2026-01-03', key: 'walk', to: null, cause }); }, null],
    ['a lower target rate, which loosens the edit limit', b => { b.edit_visible.target_fps = 30; }, /target_fps is 30/],
    ['one more scaled step', b => { b.calibration.steps.push('fight'); }, /steps\.fight is 1/],
    ['entries out of order', b => { b.history[5].date = '2025-01-01'; }, /older than/],
    ['no history', b => { delete b.history; }, /no history/],
  ];
  let bad = 0;
  for (const [name, change, want] of cases) {
    const b = good();
    change(b);
    const errors = check(b, good());
    if (want ? !errors.some(e => want.test(e)) : errors.length) {
      console.error(`self-test: wrong verdict on ${name}:`, errors);
      bad++;
    }
  }
  return bad;
}

const at = process.argv.indexOf('--base');
const base = at > 0 ? JSON.parse(fs.readFileSync(process.argv[at + 1], 'utf8')) : null;
const errors = check(JSON.parse(fs.readFileSync(FILE, 'utf8')), base);
errors.forEach(e => console.error(`playtest budget: ${e}`));
if (errors.length + selfTest()) process.exit(1);
console.log('check_budget_history: ok');
