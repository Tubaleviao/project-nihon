#!/usr/bin/env node
// Keeps ROADMAP.md honest (Phase 146; Phase 393 — it reads the tables the roadmap really has).
//   node tools/check_roadmap.js                    check ROADMAP.md, then prove the check rejects bad fixtures
//   node tools/check_roadmap.js <file>             check one roadmap file only
//   node tools/check_roadmap.js --merged <base>    also: every phase newly done since the git ref <base> is named by a
//                                                  commit in this branch's history (docs commits do not count)
//
// The roadmap says a phase's state in up to four places, and they must agree:
//   - the "Phases … are done" line of the index (numbers and ranges);
//   - the priority table, `| Priority | Phase | Title |`: the open phases in order, numbered from 1;
//   - the arc tables, `| Phase | Title | Status |`: Open, Done, Parked, Deferred, Ongoing or Aborted (more text may follow);
//   - the spec, `## Phase N`, here or, once archived, in docs/roadmap-history/ (or a "**N done.**" note here).
// A table that parses to no rows fails, so a change of format cannot turn the check off.
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const STATUS = /^(Open|Done|Parked|Deferred|Ongoing|Aborted)\b/;

function sections(text) {
  const out = new Map();
  let cur = null;
  for (const line of text.split('\n')) {
    const m = /^## Phase (\d+)\b(?:\s+—\s+(.*))?/.exec(line);
    if (m) { cur = { n: Number(m[1]), title: (m[2] || '').trim(), body: [] }; out.set(cur.n, cur); continue; }
    if (/^## /.test(line)) cur = null;
    if (cur) cur.body.push(line);
  }
  return out;
}

// "1–3, 5, 7-8" → [1, 2, 3, 5, 7, 8]
function numbers(list) {
  const out = [];
  for (const m of list.matchAll(/(\d+)(?:\s*[–-]\s*(\d+))?/g)) {
    for (let n = Number(m[1]); n <= Number(m[2] || m[1]); n++) out.push(n);
  }
  return out;
}

function doneLine(text) {
  const m = /^Phases ([\d\s,–-]+) are done\b/m.exec(text);
  return m ? numbers(m[1]) : [];
}

// The rows of every table whose header is `header`, as arrays of cells (a "|" inside a cell is written "\|").
function rows(text, header) {
  const out = [];
  let on = false;
  for (const line of text.split('\n')) {
    if (!line.startsWith('|')) { on = false; continue; }
    const cells = line.trim().slice(1, -1).split(/(?<!\\)\|/).map((c) => c.trim());
    if (cells.join('|') === header.join('|')) { on = true; continue; }
    if (on && !/^:?-+:?$/.test(cells[0])) out.push(cells);
  }
  return out;
}

const PRIORITY = ['Priority', 'Phase', 'Title'];
const ARC = ['Phase', 'Title', 'Status'];

// Returns a list of error strings. `history` maps a phase number to true when docs/roadmap-history/ has its spec.
function check(text, history) {
  const errors = [];
  const secs = sections(text);
  const done = new Set(doneLine(text));
  const priority = rows(text, PRIORITY);
  const arcs = rows(text, ARC);
  if (!done.size) errors.push('no "Phases … are done" line was parsed');
  if (!priority.length) errors.push('no row of a "| Priority | Phase | Title |" table was parsed');
  if (!arcs.length) errors.push('no row of a "| Phase | Title | Status |" table was parsed');

  const open = new Set();
  priority.forEach((cells, i) => {
    if (cells.length !== 3 || !/^\d+$/.test(cells[0]) || !/^\d+$/.test(cells[1])) { errors.push(`priority table: malformed row "${cells.join(' | ')}"`); return; }
    const n = Number(cells[1]);
    if (Number(cells[0]) !== i + 1) errors.push(`phase ${n}: priority ${cells[0]} where ${i + 1} comes next`);
    if (open.has(n)) errors.push(`phase ${n}: twice in the priority table`);
    open.add(n);
    if (done.has(n)) errors.push(`phase ${n}: done, but still in the priority table`);
    const sec = secs.get(n);
    if (!sec) errors.push(`phase ${n}: in the priority table with no "## Phase ${n}" section`);
  });

  const seen = new Set();
  for (const cells of arcs) {
    const n = Number(cells[0]);
    if (cells.length !== 3 || !/^\d+$/.test(cells[0])) { errors.push(`arc table: malformed row "${cells.join(' | ')}"`); continue; }
    const m = STATUS.exec(cells[2]);
    if (!m) { errors.push(`phase ${n}: unknown status "${cells[2]}"`); continue; }
    if (seen.has(n)) errors.push(`phase ${n}: in two arc tables`);
    seen.add(n);
    const status = m[1];
    if (status === 'Done' && !done.has(n)) errors.push(`phase ${n}: its arc table says Done, the done line does not`);
    if (status !== 'Done' && status !== 'Aborted' && done.has(n)) errors.push(`phase ${n}: done, but its arc table says ${status}`);
    if ((status === 'Open' || status === 'Ongoing') && !open.has(n)) errors.push(`phase ${n}: ${status} but not in the priority table`);
    if ((status === 'Parked' || status === 'Deferred') && open.has(n)) errors.push(`phase ${n}: ${status} but in the priority table`);
    if (['Open', 'Ongoing', 'Parked'].includes(status) && !secs.has(n)) errors.push(`phase ${n}: ${status} with no "## Phase ${n}" section`);
  }

  for (const n of done) {
    const sec = secs.get(n);
    const noted = new RegExp(`^- \\*\\*[^*]*\\b${n}\\b[^*]* done`, 'm').test(text);   // "- **326 done.** what shipped"
    if (!sec && !noted && !history(n)) errors.push(`phase ${n}: done, with no spec here or in docs/roadmap-history/`);
  }
  return errors;
}

function historyIn(dir) {
  const have = new Set();
  const aborted = new Set([200, 201]);
  if (fs.existsSync(dir)) {
    for (const f of fs.readdirSync(dir)) {
      if (!f.endsWith('.md')) continue;
      for (const m of fs.readFileSync(path.join(dir, f), 'utf8').matchAll(/^#+ .*?\bPhases? ([\d\s,–-]+)/gm)) numbers(m[1]).forEach((n) => have.add(n));
    }
  }
  return (n) => have.has(n) || aborted.has(n);
}

// The phases done in `text` and not in `baseText` that no commit subject in `subjects` names. A docs commit only writes
// about a phase; one that ships it is a feat, fix or the like, so work merged into another branch is not done here.
function unshipped(text, baseText, subjects) {
  const before = new Set(doneLine(baseText));
  const shipped = new Set();
  for (const s of subjects) {
    if (/^docs\b/i.test(s)) continue;
    for (const m of s.matchAll(/\bPhases? (\d+(?:(?:\s*[–-]\s*|,\s*|\s+and\s+)\d+)*)/gi)) numbers(m[1].replace(/and/g, ',')).forEach((n) => shipped.add(n));
  }
  return doneLine(text).filter((n) => !before.has(n) && !shipped.has(n));
}

function selfTest() {
  const road = ({ line = 'Phases 1–2, 4 are done.', prio = '| 1 | 3 | c |', arc = '| 3 | c | Open |\n| 4 | d | Done |', spec = '## Phase 3 — c\nx\n## Phase 4 — d\n**Done (x).**\n',
    prioHead = '| Priority | Phase | Title |\n|---|---|---|', arcHead = '| Phase | Title | Status |\n|---|---|---|' } = {}) =>
    `${line}\n\n${prioHead}\n${prio}\n\n${arcHead}\n${arc}\n\n${spec}`;
  const history = (n) => n <= 2;
  const cases = [
    ['a valid roadmap', road(), null],
    ['four-column arc tables (nothing parsed)', road({ arcHead: '| Phase | Title | Status | Spec |\n|---|---|---|---|', arc: '| 3 | c | Open | below |' }), /no row of a "\| Phase/],
    ['a priority table with another header', road({ prioHead: '| # | Phase | Title |\n|---|---|---|' }), /no row of a "\| Priority/],
    ['no done line', road({ line: 'Some phases are finished.' }), /no "Phases … are done" line/],
    ['a done phase its table calls Open (356–358)', road({ arc: '| 3 | c | Open |\n| 4 | d | Open |' }), /phase 4: done, but its arc table says Open/],
    ['a Done row missing from the done line', road({ line: 'Phases 1–2 are done.' }), /phase 4: its arc table says Done/],
    ['a done phase still in the priority table', road({ prio: '| 1 | 3 | c |\n| 2 | 4 | d |' }), /phase 4: done, but still in the priority/],
    ['an open phase nobody will pick', road({ arc: '| 3 | c | Open |\n| 5 | e | Open |', spec: '## Phase 3 — c\n## Phase 4 — d\n**Done**\n## Phase 5 — e\n' }), /phase 5: Open but not in the priority/],
    ['an open phase with no spec', road({ spec: '## Phase 4 — d\n**Done**\n' }), /phase 3: in the priority table with no/],
    ['a done phase with no spec anywhere', road({ line: 'Phases 1–2, 4, 9 are done.' }), /phase 9: done, with no spec/],
    ['a done phase with a note instead of a spec', road({ line: 'Phases 1–2, 4, 9 are done.', spec: '- **9 done.** x\n\n## Phase 3 — c\n## Phase 4 — d\n' }), null],
    ['priorities that skip a number', road({ prio: '| 2 | 3 | c |' }), /phase 3: priority 2 where 1/],
    ['an unknown status', road({ arc: '| 3 | c | Soon |' }), /unknown status "Soon"/],
    ['a parked phase in the priority table', road({ arc: '| 3 | c | Parked |' }), /phase 3: Parked but/],
  ];
  let bad = 0;
  for (const [name, text, want] of cases) {
    const errors = check(text, history);
    if (want === null ? errors.length : !errors.some((e) => want.test(e))) { console.error(`self-test: wrong on ${name}: ${JSON.stringify(errors)}`); bad++; }
  }
  const base = 'Phases 1–3 are done.';
  const merged = [
    ['a phase its branch ships', 'Phases 1–4 are done.', ['feat(x): d (Phase 4)'], []],
    ['a range in one commit', 'Phases 1–5 are done.', ['fix: things (Phases 4–5)'], []],
    ['a phase whose code went to another branch', 'Phases 1–4 are done.', ['docs(roadmap): Phase 4 done', 'feat: other (Phase 40)'], [4]],
    ['nothing new', base, [], []],
  ];
  for (const [name, text, subjects, want] of merged) {
    const got = unshipped(text, base, subjects);
    if (JSON.stringify(got) !== JSON.stringify(want)) { console.error(`self-test: --merged wrong on ${name}: ${JSON.stringify(got)}`); bad++; }
  }
  return bad;
}

const args = process.argv.slice(2);
const mergedAt = args.indexOf('--merged');
const base = mergedAt >= 0 ? args.splice(mergedAt, 2)[1] : null;
const root = path.join(__dirname, '..');
const target = args[0] || path.join(root, 'ROADMAP.md');
const text = fs.readFileSync(target, 'utf8');
const errors = check(text, historyIn(path.join(path.dirname(args[0] ? path.resolve(target) : target), 'docs', 'roadmap-history')));
if (mergedAt >= 0) {
  if (!base) { console.error('check_roadmap: --merged needs a git ref'); process.exit(2); }
  const git = (...a) => execFileSync('git', a, { cwd: root, encoding: 'utf8', maxBuffer: 1 << 28 });
  const subjects = git('log', '--format=%s', 'HEAD').split('\n');
  for (const n of unshipped(text, git('show', `${base}:ROADMAP.md`), subjects)) {
    errors.push(`phase ${n}: marked done, but no commit on this branch ships it (a phase is done when its pull request merges into main)`);
  }
}
errors.forEach((e) => console.error(`roadmap: ${e}`));
let bad = errors.length;
if (!args[0]) bad += selfTest();
if (bad) process.exit(1);
console.log(`check_roadmap: ok (${doneLine(text).length} done, ${rows(text, PRIORITY).length} in the priority table, ${rows(text, ARC).length} arc rows)`);
