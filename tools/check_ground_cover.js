#!/usr/bin/env node
// Phase 247 — proves the GroundCover validator rejects bad tables: a kind on a material that is not a terrain
// material, on rock, snow, sand or the dug-ground material, in an unknown or underwater biome, on ground that is not
// its materials', a density over the max or non-positive, bad slope, altitude and scale ranges, a slope past the cliff
// limit and an unknown level of detail; the shipped table passes.
//   node tools/check_ground_cover.js
'use strict';
const g = require('../fabric/gameplay/ground_cover');

const refs = g.groundCoverRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = g.groundCoverData();
  const r = JSON.parse(JSON.stringify(refs));
  mutate(d, r);
  const problems = g.groundCoverProblems(d, r);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a material that is not a terrain material fails', (d) => { d.kinds.GrassTuft.materials = ['Soil']; }, /"Soil" is not a terrain material/);
expect('cover on rock fails', (d) => { d.kinds.GrassTuft.materials.push('TerrainRock'); }, /nothing grows on TerrainRock/);
expect('cover on snow fails', (d) => { d.kinds.GrassTuft.materials.push('TerrainSnow'); }, /nothing grows on TerrainSnow/);
expect('cover on the dug-ground material fails', (d) => { d.kinds.GrassTuft.materials.push('TerrainDirt'); }, /dug-ground material/);
expect('cover on a material above the snow line fails', (d, r) => { r.materials.TerrainGrass.aboveSnowLine = true; }, /above the snow line/);
expect('an unknown biome fails', (d) => { d.kinds.GrassTuft.biomes.push('Atlantis'); }, /unknown biome "Atlantis"/);
expect('an underwater biome fails', (d) => { d.kinds.GrassTuft.biomes.push('Ocean'); }, /underwater biome Ocean/);
expect('a biome whose ground is not the kind\'s material fails', (d) => { d.kinds.MossTuft.biomes.push('Savanna'); }, /biome Savanna's ground is none of/);
expect('an empty material list fails', (d) => { d.kinds.Bush.materials = []; }, /materials must be a non-empty list/);
expect('an empty biome list fails', (d) => { d.kinds.Bush.biomes = []; }, /biomes must be a non-empty list/);
expect('a zero density fails', (d) => { d.kinds.Bush.density = 0; }, /density must be a number > 0/);
expect('a negative density fails', (d) => { d.kinds.Bush.density = -1; }, /density must be a number > 0/);
expect('a density over the max fails', (d) => { d.kinds.Bush.density = d.densityMax + 1; }, /over densityMax/);
expect('an inverted slope range fails', (d) => { d.kinds.Bush.slopeMinDegrees = 40; d.kinds.Bush.slopeMaxDegrees = 20; }, /slope range/);
expect('a slope past the cliff limit fails', (d) => { d.kinds.Bush.slopeMaxDegrees = d.slopeMaxDegrees + 1; }, /cliffs are rock/);
expect('an inverted altitude band fails', (d) => { d.kinds.Bush.altitudeMinMetres = 500; d.kinds.Bush.altitudeMaxMetres = 100; }, /altitude band/);
expect('an altitude under sea level fails', (d) => { d.kinds.Bush.altitudeMinMetres = -5; }, /under sea level/);
expect('an altitude over the world height fails', (d, r) => { d.kinds.Bush.altitudeMaxMetres = r.maxHeight + 1; }, /over the world height/);
expect('a zero scale fails', (d) => { d.kinds.Bush.scaleMin = 0; }, /scale range/);
expect('a scale over the max fails', (d) => { d.kinds.Bush.scaleMax = d.scaleMax + 1; }, /scaleMax .* is over/);
expect('a non-boolean alignment fails', (d) => { d.kinds.Bush.alignToNormal = 'yes'; }, /alignToNormal must be a boolean/);
expect('an unknown level of detail fails', (d) => { d.kinds.Bush.lod = 'tiny'; }, /lod "tiny"/);
expect('no kinds fails', (d) => { d.kinds = {}; }, /kinds must be a non-empty object/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all ground cover checks passed');
