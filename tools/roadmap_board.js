#!/usr/bin/env node
// Phase 401 — the "Development" GitHub project holds the order and status of phases, docs/roadmap/ their specs.
//   node tools/roadmap_board.js              compare them: every spec has exactly one open issue on the board, every open
//                                            phase issue has a spec
//   node tools/roadmap_board.js --list       the open phases in board order
//   node tools/roadmap_board.js --sync       open the missing issues, put them at the end of the board, then compare
//        --order 393,396     create missing issues in this order (default: by number)
//        --parked 231,233    label these `parked`;  --deferred 339  label these `deferred`
//        --dry-run           print what --sync would do
//   node tools/roadmap_board.js --self-test  prove the comparison rejects bad fixtures (no network)
// Needs `gh` with the `project` scope: gh auth refresh -s project
const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const OWNER = 'Tubaleviao';
const REPO = 'project-nihon';
const PROJECT = 2;
const SPECS = path.join(__dirname, '..', 'docs', 'roadmap');

function gh(args, input) {
  const r = spawnSync('gh', args, { encoding: 'utf8', input, maxBuffer: 1 << 26 });
  if (r.error) throw r.error;
  if (r.status) throw new Error(`gh ${args.slice(0, 3).join(' ')}: ${r.stderr.trim()}`);
  return r.stdout;
}

function graphql(query, variables = {}) {
  const out = JSON.parse(gh(['api', 'graphql', '--input', '-'], JSON.stringify({ query, variables })));
  if (out.errors) throw new Error(out.errors.map(e => e.message).join('; '));
  return out.data;
}

function readSpecs() {
  return fs.readdirSync(SPECS).filter(f => /^phase-\d+\.md$/.test(f)).map(f => {
    const m = /^# Phase (\d+) — (.*)/.exec(fs.readFileSync(path.join(SPECS, f), 'utf8'));
    if (!m) throw new Error(`docs/roadmap/${f}: no "# Phase <N> — <title>" heading`);
    return { phase: Number(m[1]), title: m[2].trim(), file: `docs/roadmap/${f}` };
  }).sort((a, b) => a.phase - b.phase);
}

function pages(query, pick) {
  const nodes = [];
  let after = null;
  do {
    const page = pick(graphql(query, { after }));
    nodes.push(...page.nodes);
    after = page.pageInfo.hasNextPage ? page.pageInfo.endCursor : null;
  } while (after);
  return nodes;
}

function readBoard() {
  let project;
  const nodes = pages(`query($after: String) { user(login: "${OWNER}") { projectV2(number: ${PROJECT}) {
    id title items(first: 100, after: $after) { pageInfo { hasNextPage endCursor } nodes {
      id isArchived fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } }
      content { ... on Issue { number repository { nameWithOwner } } } } } } } }`, d => {
    project = d.user.projectV2;
    if (!project) throw new Error(`project ${PROJECT} of ${OWNER} not found`);
    return project.items;
  });
  const items = nodes.filter(n => !n.isArchived && n.content && n.content.number
    && n.content.repository.nameWithOwner === `${OWNER}/${REPO}`)
    .map(n => ({ number: n.content.number, status: n.fieldValueByName ? n.fieldValueByName.name : '' }));
  return { id: project.id, items };
}

// Open issues labelled `phase`, by the owner only: an issue is public input.
function readIssues() {
  return pages(`query($after: String) { repository(owner: "${OWNER}", name: "${REPO}") {
    issues(first: 100, after: $after, states: OPEN, labels: ["phase"]) { pageInfo { hasNextPage endCursor }
      nodes { id number title body author { login } labels(first: 20) { nodes { name } } } } } }`, d => d.repository.issues)
    .filter(i => i.author && i.author.login === OWNER)
    .map(i => ({ ...i, labels: i.labels.nodes.map(l => l.name) }));
}

const phaseOf = issue => { const m = /^Phase (\d+): /.exec(issue.title); return m ? Number(m[1]) : null; };

function compare(specs, issues, items) {
  const errors = [];
  const at = new Map(items.map((it, i) => [it.number, { ...it, i }]));
  const byPhase = new Map();
  for (const issue of issues) {
    const n = phaseOf(issue);
    if (n === null) { errors.push(`#${issue.number}: labelled phase but not titled "Phase <N>: <title>"`); continue; }
    byPhase.set(n, [...(byPhase.get(n) || []), issue]);
  }
  for (const s of specs) {
    const found = byPhase.get(s.phase) || [];
    if (found.length !== 1) { errors.push(`phase ${s.phase}: ${found.length} open issues, expected 1`); continue; }
    const issue = found[0];
    if (issue.title !== `Phase ${s.phase}: ${s.title}`) errors.push(`#${issue.number}: title differs from the heading of ${s.file}`);
    if (!issue.body.includes(s.file)) errors.push(`#${issue.number}: does not link ${s.file}`);
    if (!at.has(issue.number)) errors.push(`#${issue.number} (phase ${s.phase}): not on the board`);
    else if (at.get(issue.number).status === 'Done') errors.push(`#${issue.number} (phase ${s.phase}): Done on the board but open`);
  }
  const known = new Set(specs.map(s => s.phase));
  for (const [n, list] of byPhase) if (!known.has(n)) errors.push(`#${list[0].number}: phase ${n} has no spec in docs/roadmap/`);
  return errors;
}

function opt(name) {
  const i = process.argv.indexOf(name);
  return i < 0 ? [] : process.argv[i + 1].split(',').map(Number);
}

function sync(specs, dry) {
  const order = opt('--order');
  const parked = new Set(opt('--parked'));
  const deferred = new Set(opt('--deferred'));
  const rank = n => (order.includes(n) ? order.indexOf(n) : order.length + n);
  const issues = readIssues();
  const board = readBoard();
  const onBoard = new Set(board.items.map(i => i.number));
  if (!dry) {
    for (const [name, color, text] of [['phase', '1D76DB', 'A roadmap phase; its spec is in docs/roadmap/'],
      ['parked', 'BFBFBF', 'Set aside by the owner, spec kept'], ['deferred', 'D4C5F9', 'Waits for something that does not exist yet']]) {
      gh(['label', 'create', name, '-R', `${OWNER}/${REPO}`, '--color', color, '--description', text, '--force']);
    }
  }
  for (const s of [...specs].sort((a, b) => rank(a.phase) - rank(b.phase))) {
    let issue = issues.find(i => phaseOf(i) === s.phase);
    if (issue && onBoard.has(issue.number)) continue;
    console.log(`phase ${s.phase}: ${issue ? `add #${issue.number}` : 'open an issue and add it'}`);
    if (dry) continue;
    if (!issue) {
      const labels = ['phase', ...(parked.has(s.phase) ? ['parked'] : []), ...(deferred.has(s.phase) ? ['deferred'] : [])];
      const body = `Spec: [${s.file}](https://github.com/${OWNER}/${REPO}/blob/main/${s.file})\n\nThe spec file is what `
        + 'gets built; this issue holds the phase\'s place and status on the board.';
      const made = JSON.parse(gh(['api', `repos/${OWNER}/${REPO}/issues`, '--input', '-'],
        JSON.stringify({ title: `Phase ${s.phase}: ${s.title}`, body, labels })));
      issue = { id: made.node_id, number: made.number };
    }
    // A new item goes to the end of the board, so creation order is board order.
    graphql('mutation($p: ID!, $c: ID!) { addProjectV2ItemById(input: {projectId: $p, contentId: $c}) { item { id } } }',
      { p: board.id, c: issue.id });
  }
}

function selfTest() {
  const spec = { phase: 7, title: 'x', file: 'docs/roadmap/phase-7.md' };
  const issue = { number: 1, title: 'Phase 7: x', body: 'Spec: docs/roadmap/phase-7.md' };
  const item = { number: 1, status: 'Todo' };
  const cases = [
    ['a matching board', [spec], [issue], [item], null],
    ['a spec with no issue', [spec], [], [], /0 open issues/],
    ['a spec with two issues', [spec], [issue, { ...issue, number: 2 }], [item], /2 open issues/],
    ['an issue that is not on the board', [spec], [issue], [], /not on the board/],
    ['an issue with no spec', [], [issue], [item], /no spec/],
    ['an open issue shown as Done', [spec], [issue], [{ ...item, status: 'Done' }], /Done on the board/],
    ['an issue that does not link its spec', [spec], [{ ...issue, body: '' }], [item], /does not link/],
    ['a title that differs', [spec], [{ ...issue, title: 'Phase 7: y' }], [item], /title differs/],
  ];
  let bad = 0;
  for (const [name, specs, issues, items, want] of cases) {
    const errors = compare(specs, issues, items);
    if (want ? !errors.some(e => want.test(e)) : errors.length) {
      console.error(`self-test: wrong verdict on ${name}:`, errors);
      bad++;
    }
  }
  if (bad) process.exit(1);
  console.log('roadmap_board: self-test ok');
}

function main() {
  const has = f => process.argv.includes(f);
  if (has('--self-test')) return selfTest();
  const specs = readSpecs();
  if (has('--sync')) {
    sync(specs, has('--dry-run'));
    if (has('--dry-run')) return;
  }
  const issues = readIssues();
  const { items } = readBoard();
  if (has('--list')) {
    for (const it of items) {
      const issue = issues.find(i => i.number === it.number);
      if (issue) console.log([issue.title, `#${it.number}`, it.status || '-', ...issue.labels.filter(l => l !== 'phase')].join('\t'));
    }
    return;
  }
  let errors = compare(specs, issues, items);
  // GitHub lists a new item a few seconds after adding it.
  for (let i = 0; has('--sync') && errors.length && i < 5; i++) {
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 3000);
    errors = compare(specs, readIssues(), readBoard().items);
  }
  errors.forEach(e => console.error(`board: ${e}`));
  if (errors.length) process.exit(1);
  console.log(`roadmap_board: ok, ${specs.length} phases`);
}

try { main(); } catch (e) { console.error(`roadmap_board: ${e.message}`); process.exit(2); }
