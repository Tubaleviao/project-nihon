#!/usr/bin/env node
// Phase 401 — a tidy root and links that work. Fails when a Markdown file outside ROOT_MD is tracked at the root, or
// when a tracked Markdown file outside bible/ and wiki/ (generated) has a relative link to a file that does not exist.
//   node tools/check_docs.js    check the repository, then prove the check rejects bad fixtures
const { execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const ROOT_MD = new Set(['README.md', 'THIRD_PARTY.md', 'CHANGELOG.md', 'CLAUDE.md', 'AGENTS.md']);

function links(text) {
  // Code is not a link: drop fenced blocks and inline code first.
  const prose = text.replace(/^(```|~~~)[\s\S]*?^\1/gm, '').replace(/`[^`\n]*`/g, '');
  return [...prose.matchAll(/\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/g)].map(m => m[1])
    .concat([...prose.matchAll(/(?:src|href)="([^"]+)"/g)].map(m => m[1]));
}

// `files` are the tracked paths, with forward slashes. Returns a list of error strings.
function check(root, files) {
  const errors = [];
  for (const f of files) {
    if (!f.endsWith('.md') || /^(bible|wiki)\//.test(f)) continue;
    if (!f.includes('/') && !ROOT_MD.has(f)) errors.push(`${f}: not allowed at the root, put it in docs/`);
    for (const link of links(fs.readFileSync(path.join(root, f), 'utf8'))) {
      if (/^([a-z][a-z0-9+.-]*:|#|\/\/)/i.test(link)) continue;
      const target = decodeURIComponent(link.split(/[?#]/)[0]);
      const at = target.startsWith('/') ? path.join(root, target) : path.join(root, path.dirname(f), target);
      if (!fs.existsSync(at)) errors.push(`${f}: broken link ${link}`);
    }
  }
  return errors;
}

function selfTest() {
  const cases = [
    ['valid files', { 'README.md': '[a](docs/a.md#x) [w](https://x.y) [h](#top) `[c](no.md)`\n', 'docs/a.md': '[r](../README.md)\n' }, null],
    ['ROADMAP.md at the root', { 'ROADMAP.md': '# R\n' }, /not allowed at the root/],
    ['a broken link', { 'docs/a.md': '[x](gone.md)\n' }, /broken link/],
    ['a broken image', { 'README.md': '<img src="docs/no.gif">\n' }, /broken link/],
  ];
  let bad = 0;
  for (const [name, tree, want] of cases) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'docs-'));
    for (const [f, text] of Object.entries(tree)) {
      fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true });
      fs.writeFileSync(path.join(dir, f), text);
    }
    const errors = check(dir, Object.keys(tree));
    fs.rmSync(dir, { recursive: true });
    if (want ? !errors.some(e => want.test(e)) : errors.length) {
      console.error(`self-test: wrong verdict on ${name}:`, errors);
      bad++;
    }
  }
  return bad;
}

const root = path.join(__dirname, '..');
const tracked = execFileSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8', maxBuffer: 1 << 26 }).split('\0');
const errors = check(root, tracked.filter(f => f && fs.existsSync(path.join(root, f))));
errors.forEach(e => console.error(`docs: ${e}`));
if (errors.length + selfTest()) process.exit(1);
console.log('check_docs: ok');
