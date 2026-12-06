// Renders the generated wiki/ and bible/ markdown into site-dist/ for GitHub Pages.
//   node build.mjs   (run from site/; exits 1 on any error or broken internal link)
// wiki/ lands at the root of site-dist, bible/ under site-dist/bible/.
import { readFile, writeFile, readdir, rm, mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Marked } from 'marked';

const LABELS = {
  home: 'Home',
  bible: 'Bible',
  discussions: 'Discussions',
  repo: 'Repository',
};
const DISCUSSIONS_URL = 'https://github.com/Tubaleviao/project-nihon/discussions';
const REPO_URL = 'https://github.com/Tubaleviao/project-nihon';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..');
const OUT = path.join(ROOT, 'site-dist');
// [source dir relative to ROOT, output dir relative to OUT]
const SOURCES = [
  { src: 'wiki', dest: '' },
  { src: 'bible', dest: 'bible' },
];

async function walkMarkdown(dir, prefix = '') {
  const entries = await readdir(dir, { withFileTypes: true });
  const found = [];
  for (const e of entries) {
    const rel = prefix ? `${prefix}/${e.name}` : e.name;
    if (e.isDirectory()) found.push(...(await walkMarkdown(path.join(dir, e.name), rel)));
    else if (e.isFile() && e.name.endsWith('.md')) found.push(rel);
  }
  return found.sort();
}

function stripGenerated(text) {
  // Drop the leading "<!-- @generated ... -->" marker and the YAML frontmatter block.
  let body = text.replace(/^﻿?\s*<!--\s*@generated[\s\S]*?-->\s*/, '');
  let title = null;
  const fm = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(body);
  if (fm) {
    const t = /^title:\s*(.*?)\s*$/m.exec(fm[1]);
    if (t) title = t[1].replace(/^(["'])(.*)\1$/, '$2').replace(/\\"/g, '"');
    body = body.slice(fm[0].length);
  }
  return { body, title };
}

const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

// Generated prose has text such as `<TitleId>` that is not HTML: escape raw HTML so it stays visible.
const markdown = new Marked({ gfm: true, renderer: { html: (token) => esc(token.text) } });

function isExternal(href) {
  return /^[a-z][a-z0-9+.-]*:/i.test(href) || href.startsWith('//');
}

// Rewrites relative .md links to .html and collects link targets to verify.
// Returns { text, links: [{ line, href, target }] } where target is the output-relative path.
function rewriteLinks(text, outRel) {
  const links = [];
  const inline = /\]\((<[^>]*>|[^)\s]+)(?:\s+(?:"[^"]*"|'[^']*'))?\)/g;
  const refDef = /^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)/;
  const lines = text.split('\n').map((line, i) => {
    let out = line.replace(inline, (m, raw) => {
      const href = raw.replace(/^<|>$/g, '');
      const rewritten = rewriteOne(href, outRel, i + 1, links);
      if (rewritten === href) return m;
      const at = m.indexOf(raw);
      return m.slice(0, at) + (raw.startsWith('<') ? `<${rewritten}>` : rewritten) + m.slice(at + raw.length);
    });
    const def = refDef.exec(out);
    if (def) {
      const raw = def[1];
      const href = raw.replace(/^<|>$/g, '');
      const rewritten = rewriteOne(href, outRel, i + 1, links);
      if (rewritten !== href) {
        const at = out.indexOf(raw, def[0].length - raw.length);
        out = out.slice(0, at) + (raw.startsWith('<') ? `<${rewritten}>` : rewritten) + out.slice(at + raw.length);
      }
    }
    return out;
  });
  return { text: lines.join('\n'), links };
}

function rewriteOne(href, outRel, line, links) {
  if (href === '' || href.startsWith('#') || isExternal(href)) return href;
  const hash = href.search(/[#?]/);
  const pathPart = hash === -1 ? href : href.slice(0, hash);
  const suffix = hash === -1 ? '' : href.slice(hash);
  if (pathPart === '') return href;
  const rewrittenPath = pathPart.endsWith('.md') ? `${pathPart.slice(0, -3)}.html` : pathPart;
  let decoded = rewrittenPath;
  try { decoded = decodeURI(rewrittenPath); } catch { /* keep raw */ }
  const base = decoded.startsWith('/') ? decoded.slice(1) : path.posix.join(path.posix.dirname(outRel), decoded);
  links.push({ line, href, target: path.posix.normalize(base) });
  return `${rewrittenPath}${suffix}`;
}

function pageHtml({ title, body, outRel }) {
  const depth = outRel.split('/').length - 1;
  const up = '../'.repeat(depth);
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
</head>
<body>
<nav>
<a href="${up}index.html">${LABELS.home}</a> |
<a href="${up}bible/index.html">${LABELS.bible}</a> |
<a href="${DISCUSSIONS_URL}">${LABELS.discussions}</a> |
<a href="${REPO_URL}">${LABELS.repo}</a>
</nav>
<main>
${body}
</main>
</body>
</html>
`;
}

async function main() {
  // 1. Collect source pages and the set of output files they will produce.
  const pages = [];
  for (const { src, dest } of SOURCES) {
    const dir = path.join(ROOT, src);
    const files = await walkMarkdown(dir);
    if (files.length === 0) throw new Error(`no markdown found under ${src}/`);
    for (const rel of files) {
      const outRel = path.posix.join(dest, rel.replace(/\.md$/, '.html'));
      const text = await readFile(path.join(dir, rel), 'utf8');
      pages.push({ src: `${src}/${rel}`, outRel, text });
    }
  }
  const outputs = new Set(pages.map((p) => p.outRel));

  // 2. Rewrite links and check that every internal target is a rendered file.
  const broken = [];
  for (const page of pages) {
    const { body, title } = stripGenerated(page.text);
    const rewritten = rewriteLinks(body, page.outRel);
    page.body = rewritten.text;
    page.title = title;
    for (const l of rewritten.links) {
      if (!outputs.has(l.target)) broken.push({ file: page.src, line: l.line, href: l.href });
    }
  }
  if (broken.length) {
    for (const b of broken) console.error(`broken link: ${b.file}:${b.line}: ${b.href}`);
    console.error(`build failed: ${broken.length} broken internal link(s)`);
    process.exit(1);
  }

  // 3. Render and write.
  await rm(OUT, { recursive: true, force: true });
  for (const page of pages) {
    const html = markdown.parse(page.body, { async: false });
    const title = page.title || firstHeading(page.body) || path.posix.basename(page.outRel, '.html');
    const dest = path.join(OUT, page.outRel);
    await mkdir(path.dirname(dest), { recursive: true });
    await writeFile(dest, pageHtml({ title, body: html, outRel: page.outRel }), 'utf8');
  }
  await writeFile(path.join(OUT, '.nojekyll'), '', 'utf8');
  console.log(`built ${pages.length} pages into ${path.relative(process.cwd(), OUT) || OUT}`);
}

function firstHeading(body) {
  const m = /^# (.+)$/m.exec(body);
  return m ? m[1].trim() : null;
}

main().catch((err) => {
  console.error(`build failed: ${err.stack || err.message || err}`);
  process.exit(1);
});
