#!/usr/bin/env node
// Phase 235 — proves the Roads validator rejects bad tables: a multiplier below 1 (or over the cap), a mount that gains
// more than a walker, tiers that do not rise, a surface with no recipe or a recipe that does not exist or does not make
// its material, an unknown or shared material, an unknown skill or work, a zero xp, a road that wears out in fewer than
// the minimum crossings, a surface that takes more digging than its share of the laying, and a missing catalog key; the shipped table passes.
//   node tools/check_roads.js
'use strict';
const fs = require('fs');
const path = require('path');
const r = require('../fabric/gameplay/roads');

function catalog() {
  const text = fs.readFileSync(path.join(__dirname, '../locale/ui.csv'), 'utf8');
  const records = []; let rec = []; let cur = ''; let q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) { if (c === '"' && text[i + 1] === '"') { cur += '"'; i++ } else if (c === '"') q = false; else cur += c }
    else if (c === '"') q = true;
    else if (c === ',') { rec.push(cur); cur = '' }
    else if (c === '\n') { rec.push(cur); records.push(rec); rec = []; cur = '' }
    else if (c !== '\r') cur += c;
  }
  if (cur || rec.length) { rec.push(cur); records.push(rec) }
  const head = records[0];
  const out = {};
  for (const loc of ['en', 'pt_BR']) { const i = head.indexOf(loc); out[loc] = new Set(records.slice(1).filter((r) => r[i]).map((r) => r[0])) }
  return out;
}

const refs = { ...r.roadsRefs(), catalog: catalog() };
let failed = 0;
function expect(label, mutate, pattern) {
  const d = r.roadsData();
  const f = JSON.parse(JSON.stringify({ ...refs, catalog: undefined })); f.catalog = refs.catalog;
  mutate(d, f);
  const problems = r.roadsProblems(d, f);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' - ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a walk multiplier below 1 fails', (d) => { d.surfaces.gravel.walkMultiplier = 0.9; }, /gravel\.walkMultiplier 0\.9 is below 1/);
expect('a mount multiplier below 1 fails', (d) => { d.surfaces.packed_dirt.mountMultiplier = 0.95; }, /packed_dirt\.mountMultiplier 0\.95 is below 1/);
expect('a multiplier over the cap fails', (d) => { d.surfaces.stone_paving.walkMultiplier = 9; }, /over multiplierMax/);
expect('a non-number multiplier fails', (d) => { d.surfaces.gravel.walkMultiplier = 'fast'; }, /walkMultiplier must be a number/);
expect('a mount that gains more than a walker fails', (d) => { d.surfaces.gravel.mountMultiplier = 1.3; }, /mountMultiplier 1\.3 is over walkMultiplier/);
expect('a higher tier that is not faster fails', (d) => { d.surfaces.stone_paving.walkMultiplier = 1.2; }, /does not beat tier 2/);
expect('a duplicate tier fails', (d) => { d.surfaces.gravel.tier = 1; }, /tiers are distinct/);
expect('a surface with no recipe fails', (d) => { delete d.surfaces.gravel.recipe; }, /gravel has no recipe/);
expect('a recipe that does not exist fails', (d) => { d.surfaces.gravel.recipe = 'RecipeNope'; }, /"RecipeNope" is not a recipe/);
expect('a recipe that makes another material fails', (d) => { d.surfaces.gravel.recipe = 'RecipePackedDirt'; }, /does not make Gravel/);
expect('an unknown material fails', (d) => { d.surfaces.gravel.material = 'Mud'; }, /"Mud" is not a made material/);
expect('a natural material fails', (d) => { d.surfaces.gravel.material = 'Soil'; }, /"Soil" is not a made material/);
expect('a material shared by two surfaces fails', (d) => { d.surfaces.gravel.material = 'PackedDirt'; }, /already packed_dirt's/);
expect('an unknown skill fails', (d) => { d.surfaces.gravel.skill = 'Dancing'; }, /"Dancing" is not a skill/);
expect('a skill other than the pave row fails', (d) => { d.surfaces.gravel.skill = 'Mining'; }, /not the skill of the pave work row/);
expect('a zero xp fails', (d) => { d.surfaces.gravel.xp = 0; }, /xp must be an integer >= 1/);
expect('a zero laying time fails', (d) => { d.surfaces.gravel.layingSeconds = 0; }, /layingSeconds must be a number > 0/);
expect('a surface that takes more digging than laying fails', (d, f) => { f.digSeconds.RecipePackedDirt *= 6; }, /RecipePackedDirt takes 0\.42 s of digging a tile/);
expect('a shorter laying time counts the digging against it', (d) => { d.surfaces.packed_dirt.layingSeconds = 0.5; }, /over 10% of its 0\.5 s of laying/);
expect('a road that wears out too fast fails', (d) => { d.surfaces.gravel.wearPerCrossing = 100; }, /wears it out in under/);
expect('a non-positive durability fails', (d) => { d.surfaces.gravel.durability = 0; }, /durability must be a number > 0/);
expect('a work no tool can do fails', (d, f) => { d.work = 'teleport'; }, /is not a work of the equipment table/);
expect('no surfaces fails', (d) => { d.surfaces = {}; }, /at least one road surface/);
expect('a missing work row fails', (d, f) => { f.paveRow = null; }, /no `pave` row/);
expect('a missing catalog key in en fails', (d, f) => { f.catalog.en = new Set([...f.catalog.en].filter((k) => k !== d.keys.noItem)); }, /catalog en has no key road\.no_item/);
expect('a missing catalog key in pt_BR fails', (d, f) => { f.catalog.pt_BR = new Set([...f.catalog.pt_BR].filter((k) => k !== d.keys.notGround)); }, /catalog pt_BR has no key road\.not_ground/);
expect('a malformed catalog key fails', (d) => { d.keys.laid = 'Laid!'; }, /keys\.laid must be a dotted catalog key/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all roads checks passed');
