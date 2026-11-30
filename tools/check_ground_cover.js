#!/usr/bin/env node
// Phase 247 — proves the ground cover validator rejects bad tables: a kind on a material that is not a terrain
// material, on the dug-ground material, an unknown biome, a negative or over-max density, an inverted slope,
// altitude or scale range, an altitude under sea level, a bad level of detail, and a bad fade; the shipped table passes.
//   node tools/check_ground_cover.js
'use strict';
const g = require('../fabric/world/ground_cover');

const refs = g.groundCoverRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.groundCoverData();
  mutate(d);
  const problems = g.groundCoverProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a material that is not a terrain material fails', (d) => { d.kinds.GrassTuft.materials.push('Grass'); }, /"Grass" is not a terrain material/);
expect('the dug-ground material fails', (d) => { d.kinds.Bush.materials.push('TerrainDirt'); }, /dug-ground material/);
expect('no materials fails', (d) => { d.kinds.Bush.materials = []; }, /materials must be a non-empty list/);
expect('an unknown biome fails', (d) => { d.kinds.Bush.biomes.Atlantis = 1; }, /unknown biome "Atlantis"/);
expect('a negative density fails', (d) => { d.kinds.Bush.biomes.Taiga = -1; }, /must be a number >= 0/);
expect('a density over the max fails', (d) => { d.kinds.GrassTuft.biomes.Taiga = d.densityMax + 1; }, /over densityMax/);
expect('an inverted slope range fails', (d) => { d.kinds.GrassTuft.slopeMin = 50; }, /slope range/);
expect('a slope over 90 fails', (d) => { d.kinds.GrassTuft.slopeMax = 95; }, /slope range/);
expect('an inverted altitude band fails', (d) => { d.kinds.Bush.altitudeMin = 900; }, /altitudeMin must be under altitudeMax/);
expect('an altitude under sea level fails', (d) => { d.kinds.Bush.altitudeMin = -10; }, /under sea level/);
expect('an inverted scale range fails', (d) => { d.kinds.Bush.scaleMin = 3; }, /scale range/);
expect('a bad detail fails', (d) => { d.kinds.Bush.detail = 'far'; }, /detail must be/);
expect('a non-boolean align fails', (d) => { d.kinds.Bush.alignToNormal = 1; }, /alignToNormal/);
expect('a huge sway fails', (d) => { d.kinds.Bush.windSway = 5; }, /windSway/);
expect('a fade with min over base fails', (d) => { d.fade.minMetres = 500; }, /fade needs/);
expect('a zero falloff fails', (d) => { d.fade.falloff = 0; }, /falloff/);
expect('no kinds fails', (d) => { d.kinds = {}; }, /at least one plant kind/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('ground cover validator OK');
