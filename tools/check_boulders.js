#!/usr/bin/env node
// Phase 303 — proves the Boulders validator rejects bad tables: a negative density, a kind's size over twice the dig
// brush radius cap, a minimum size over the maximum, a missing kind, two kinds of one shape, shares not summing to 1 (Phase 360), an ore share outside [0, 1], an unknown biome or host rock, a rocky threshold
// outside the world, a newcomer minimum the ring cannot hold, a non-pick brush that cuts rock, and a missing catalog
// key; the shipped table passes.
//   node tools/check_boulders.js
'use strict';
const fs = require('fs');
const path = require('path');
const b = require('../fabric/gameplay/boulders');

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

const refs = { ...b.bouldersRefs(), catalog: catalog() };
let failed = 0;
function expect(label, mutate, pattern) {
  const d = b.bouldersData();
  const r = JSON.parse(JSON.stringify({ ...refs, catalog: undefined, filled: undefined })); r.catalog = refs.catalog; r.filled = new Set(refs.filled);
  mutate(d, r);
  const problems = b.bouldersProblems(d, r);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a negative density fails', (d) => { d.biomes.Alpine.density = -1; }, /Alpine\.density must be a number >= 0/);
expect('a density over the max fails', (d) => { d.biomes.Alpine.density = d.densityMax + 1; }, /over densityMax/);
expect('a kind reaching past the brush radius cap fails', (d, r) => { d.kinds.stone.sizeMaxMetres = 2 * r.brushRadiusCap + 0.1; }, /kinds\.stone\.sizeMaxMetres .* over the dig brush radius cap/);
expect('a blocky kind whose corners reach past the cap fails', (d, r) => { d.kinds.ore.sizeMaxMetres = 2 * r.brushRadiusCap; d.kinds.ore.heightRatio = 0.1; }, /kinds\.ore\.sizeMaxMetres .*\(blocky\) reaches .* over the dig brush radius cap/);
expect('a top taller than the cap fails', (d) => { d.kinds.ore.heightRatio = 1; }, /kinds\.ore: its tallest top .* over the dig brush radius cap/);
expect('a blocky reach under 2^0.25 fails', (d) => { d.shapeReach.blocky = 1.1; }, /shapeReach\.blocky 1\.1 is under/);
expect('a missing shape reach fails', (d) => { delete d.shapeReach.round; }, /shapeReach\.round must be a number >= 1/);
expect('an unknown kind fails', (d) => { d.kinds.ores = { ...d.kinds.ore }; }, /kinds\.ores: unknown kind/);
expect('a host stone no terrain material fills fails', (d, r) => { r.filled = new Set([...r.filled].filter((m) => m !== 'Ashite')); }, /host "Ashite" is in no terrain material's fills/);
expect('an ore no terrain material fills fails', (d, r) => { r.filled = new Set([...r.filled].filter((m) => m !== 'Ferrite')); }, /oreMaterial "Ferrite" is in no terrain material's fills/);
expect('a kind min over max fails', (d) => { d.kinds.stone.sizeMinMetres = 2; d.kinds.stone.sizeMaxMetres = 1; }, /kinds\.stone: sizeMinMetres .* over sizeMaxMetres/);
expect('a zero kind size fails', (d) => { d.kinds.stone.sizeMinMetres = 0; }, /kinds\.stone: .*must be numbers > 0/);
expect('a missing kind fails', (d) => { delete d.kinds.stone; }, /kinds\.stone is missing/);
expect('an unknown shape fails', (d) => { d.kinds.ore.shape = 'star'; }, /kinds\.ore\.shape "star" is not one of/);
expect('two kinds of one shape fail', (d) => { d.kinds.ore.shape = d.kinds.stone.shape; }, /share the shape .* must look different/);
expect('a height ratio over 1 fails', (d) => { d.kinds.ore.heightRatio = 1.5; }, /kinds\.ore\.heightRatio must be in/);
expect('a jag over the max fails', (d, r) => { d.kinds.ore.jagSteps = r.jagMax + 1; }, /kinds\.ore\.jagSteps must be an integer/);
expect('shares that do not sum to 1 fail', (d) => { d.biomes.Desert.stoneShare = 0.5; }, /Desert: oreShare .* stoneShare .* must sum to 1/);
expect('a stone share over 1 fails', (d) => { d.biomes.Desert.stoneShare = 1.5; }, /stoneShare must be in \[0, 1\]/);
expect('a bigger ore kind makes a ring too small for the minimum fail', (d) => { d.newcomer.radiusMetres = 4; }, /the ring cannot hold them/);
expect('an ore share over 1 fails', (d) => { d.biomes.Desert.oreShare = 1.5; }, /oreShare must be in \[0, 1\]/);
expect('a negative ore share fails', (d) => { d.biomes.Desert.oreShare = -0.1; }, /oreShare must be in \[0, 1\]/);
expect('an unknown biome fails', (d) => { d.biomes.Atlantis = { ...d.biomes.Desert }; }, /Atlantis: unknown biome/);
expect('a missing biome fails', (d) => { delete d.biomes.Savanna; }, /biomes\.Savanna is missing/);
expect('a host rock that is not stone fails', (d) => { d.biomes.Desert.host = 'Ferrite'; }, /host "Ferrite" is not a natural stone/);
expect('a rocky threshold under sea level fails', (d) => { d.biomes.Alpine.rockyAboveMetres = -5; }, /rockyAboveMetres must be null or in/);
expect('a rocky threshold over the world height fails', (d, r) => { d.biomes.Alpine.rockyAboveMetres = r.maxHeight + 1; }, /rockyAboveMetres must be null or in/);
expect('a rocky threshold above the biome ceiling fails', (d) => { d.biomes.Tundra.rockyAboveMetres = 300; }, /above the biome's altitude ceiling/);
expect('a rocky threshold under the biome floor fails', (d) => { d.biomes.Alpine.rockyAboveMetres = 50; }, /below the biome's altitude floor/);
expect('a newcomer minimum the ring cannot hold fails', (d) => { d.newcomer.minCount = 500; }, /the ring cannot hold them/);
expect('a zero newcomer minimum fails', (d) => { d.newcomer.minCount = 0; }, /newcomer\.minCount must be an integer >= 1/);
expect('a tiny ring for the minimum fails', (d) => { d.newcomer.radiusMetres = 2; }, /the ring cannot hold them/);
expect('a ring wider than the newcomer ground resource radius fails', (d, r) => { d.newcomer.radiusMetres = r.groundResourceRadius + 1; }, /over the newcomer ground's resource radius/);
expect('a shovel that cuts rock fails', (d, r) => { r.brushRoles.StoneShovel.cuts.push('Ashite'); }, /only a pick takes natural rock or ore/);
expect('hands that cut ore fail', (d, r) => { r.brushRoles.hands.cuts.push('Ferrite'); }, /only a pick takes natural rock or ore/);
expect('a missing needs-a-pick catalog key fails', (d, r) => { r.catalog.pt_BR = new Set([...r.catalog.pt_BR].filter((k) => k !== d.needsPickKey)); }, /catalog pt_BR has no key hold\.needs_pick/);
expect('a missing needs-a-pick catalog key in en fails', (d, r) => { r.catalog.en = new Set([...r.catalog.en].filter((k) => k !== d.needsPickKey)); }, /catalog en has no key hold\.needs_pick/);
expect('a zero ore minimum fails', (d) => { d.newcomer.minOreCount = 0; }, /minOreCount must be an integer >= 1/);
expect('an ore minimum over the count fails', (d) => { d.newcomer.minOreCount = d.newcomer.minCount + 1; }, /minOreCount .* over minCount/);
expect('a ring wider than the tutorial marker radius fails', (d, r) => { d.newcomer.radiusMetres = 31; r.tutorialMarkerRadius = 30; }, /over the tutorial mine_stone marker radius 30/);
expect('an ocean with boulders fails', (d) => { d.biomes.Ocean.density = 1; }, /Ocean: underwater biome must have density 0/);
expect('an ocean with a rocky threshold fails', (d) => { d.biomes.Ocean.rockyAboveMetres = 100; }, /Ocean: underwater biome must have rockyAboveMetres null/);
expect('a newcomer ground biome without boulders fails', (d, r) => { d.biomes[r.groundBiomes[0]].density = 0; }, /newcomer ground biome needs density > 0/);
expect('a newcomer ground biome without ore fails', (d, r) => { d.biomes[r.groundBiomes[0]].oreShare = 0; }, /needs oreShare > 0/);
expect('an ore that is not rock fails', (d) => { d.oreMaterial = 'Soil'; }, /oreMaterial "Soil"/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all boulders checks passed');
