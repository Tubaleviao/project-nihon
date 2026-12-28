#!/usr/bin/env node
// Keeps the phase specs honest (Phase 146, rewritten by Phase 401: one file per open phase, no index).
//   node tools/check_roadmap.js          check docs/roadmap/ and docs/roadmap-history/, then prove the check rejects bad fixtures
//   node tools/check_roadmap.js <root>   check another checkout only
// Order and status live on the board; tools/roadmap_board.js compares the board with the specs.
const fs = require('fs');
const os = require('os');
const path = require('path');

const OTHER_FILES = new Set(['README.md', 'ideas.md']);
const HEADING = /^#{1,2} Phase (\d+)\b/gm;

const phases = text => [...text.replace(/\r/g, '').matchAll(HEADING)].map(m => Number(m[1]));

function statusTable(text) {
  return text.split(/\r?\n/).some(l => /^\s*\|/.test(l)
    && l.split('|').some(c => /^(status|priority)$/i.test(c.trim())));
}

// Returns a list of error strings.
function check(root) {
  const errors = [];
  const owner = new Map(); // phase number -> file that specifies it
  const claim = (n, file) => {
    if (owner.has(n)) errors.push(`phase ${n} is specified in both ${owner.get(n)} and ${file}`);
    else owner.set(n, file);
  };
  const read = (dir, f) => fs.readFileSync(path.join(root, dir, f), 'utf8');
  const list = dir => (fs.existsSync(path.join(root, dir)) ? fs.readdirSync(path.join(root, dir)).sort() : []);

  const open = list('docs/roadmap');
  if (!open.length) errors.push('docs/roadmap/ is missing or empty');
  for (const f of open) {
    const file = `docs/roadmap/${f}`;
    const m = /^phase-(\d+)\.md$/.exec(f);
    if (!m && !OTHER_FILES.has(f)) { errors.push(`${file}: expected phase-<N>.md`); continue; }
    const text = read('docs/roadmap', f);
    if (statusTable(text)) errors.push(`${file}: has a status or priority table; order and status live on the board`);
    const found = phases(text);
    if (!m) {
      if (found.length) errors.push(`${file}: specifies phase ${found[0]}; give it a file of its own`);
      continue;
    }
    const n = Number(m[1]);
    const first = /^# Phase (\d+) — \S/.exec(text);
    if (!first || Number(first[1]) !== n) errors.push(`${file}: the first line must be "# Phase ${n} — <title>"`);
    if (found.length > 1) errors.push(`${file}: holds more than one phase`);
    const at = text.search(/^\*\*Acceptance criteria\*\*/m);
    if (at < 0 || !/^- \S/m.test(text.slice(at))) errors.push(`${file}: no acceptance criteria`);
    claim(n, file);
  }
  const openCount = owner.size;
  for (const f of list('docs/roadmap-history')) {
    if (!f.endsWith('.md')) continue;
    for (const n of new Set(phases(read('docs/roadmap-history', f)))) claim(n, `docs/roadmap-history/${f}`);
  }
  // Phase 393: a check that reads nothing passes everything, so finding no phase is an error. The history always has
  // some; no open phase is only the end of the roadmap (a missing folder is caught above).
  if (owner.size === openCount) errors.push('docs/roadmap-history/: no done phase found');
  return errors;
}

function selfTest() {
  const good = {
    'docs/roadmap/README.md': '# Roadmap\n',
    'docs/roadmap/phase-7.md': '# Phase 7 — x\n\n**Acceptance criteria**\n- a\n',
    'docs/roadmap-history/phases-1.md': '# Roadmap history — Phase 1\n\n## Phase 1 — y\n',
  };
  const spec = 'docs/roadmap/phase-7.md';
  const cases = [
    ['a valid roadmap', {}, null],
    ['a heading that differs from the file name', { [spec]: good[spec].replace('Phase 7', 'Phase 8') }, /first line/],
    ['a spec with no acceptance criteria', { [spec]: '# Phase 7 — x\n\nText.\n' }, /no acceptance criteria/],
    ['an empty criteria list', { [spec]: '# Phase 7 — x\n\n**Acceptance criteria**\n' }, /no acceptance criteria/],
    ['a phase both open and in history', { 'docs/roadmap-history/phases-7.md': '## Phase 7 — x\n' }, /both/],
    ['no phase in the history', { 'docs/roadmap-history/phases-1.md': '# Roadmap history\n' }, /no done phase/],
    ['every phase done', { [spec]: null }, null],
    ['no open folder', { [spec]: null, 'docs/roadmap/README.md': null }, /missing or empty/],
    ['a phase twice in history', { 'docs/roadmap-history/b.md': '## Phase 1 — y\n' }, /both/],
    ['a status table', { 'docs/roadmap/README.md': '| Phase | Status |\n|---|---|\n| 7 | Open |\n' }, /status or priority table/],
    ['a stray file', { 'docs/roadmap/notes.md': 'x\n' }, /expected phase/],
  ];
  let bad = 0;
  for (const [name, change, want] of cases) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'roadmap-'));
    for (const [f, text] of Object.entries({ ...good, ...change })) {
      if (text === null) continue;
      fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true });
      fs.writeFileSync(path.join(dir, f), text);
    }
    const errors = check(dir);
    fs.rmSync(dir, { recursive: true });
    if (want ? !errors.some(e => want.test(e)) : errors.length) {
      console.error(`self-test: wrong verdict on ${name}:`, errors);
      bad++;
    }
  }
  return bad;
}

const root = process.argv[2];
const errors = check(root || path.join(__dirname, '..'));
errors.forEach(e => console.error(`roadmap: ${e}`));
if (errors.length + (root ? 0 : selfTest())) process.exit(1);
console.log('check_roadmap: ok');
