#!/usr/bin/env node
// Phase 236 — proves the Barber rules reject bad tables: a dye whose colour is not a creation colour, a creation colour
// no dye paints, and a fabric without a `stylist bench` station and its placement item.
//   node tools/check_barber.js
'use strict';
const b = require('../fabric/gameplay/barber');
const baseRefs = b.barberRefs();
let failed = 0;
function expect(label, mutate, pattern, mutateRefs) {
  const d = b.barberData();
  const refs = JSON.parse(JSON.stringify(baseRefs));
  mutate(d);
  if (mutateRefs) mutateRefs(refs);
  const problems = b.barberProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped barber table is valid', () => {}, null);
expect('a dye whose colour is not a creation colour fails', (d) => { d.dyes.NightHairDye.colors.push(7); }, /colour 7 is not a creation colour/);
expect('a creation colour no dye paints fails', (d) => { d.dyes.NightHairDye.colors = [33]; }, /creation colour 37 has no dye/);
expect('a colour painted by two dyes fails', (d) => { d.dyes.GoldHairDye.colors.push(33); }, /already painted/);
expect('a dye that is not an item fails', (d) => { d.dyes.GhostDye = { colors: [] }; }, /GhostDye is not an item/);
expect('a fabric without a stylist bench station fails', () => {}, /no stylist bench station/, (r) => { delete r.stations['stylist bench']; });
expect('a stylist bench station placed with another item fails', () => {}, /is placed with "WritingStation"/, (r) => { r.stations['stylist bench'].placementItem = 'WritingStation'; });
expect('scissors that are not an item fail', (d) => { d.scissors = 'Shears'; }, /scissors "Shears" is not an item/);
expect('a non-positive wear fails', (d) => { d.scissorsWear = 0; }, /scissorsWear/);
const recipes = require('../fabric/gameplay/recipes');
const made = recipes.RecipeStylistBench && recipes.RecipeStylistBench.fields.recipe.defaultValue;
const built = made && made.station === 'carpentry bench' && made.outputs[0].item === 'StylistBench';
console.log(`${built ? 'ok  ' : 'FAIL'} the stylist bench is built at a carpentry bench`);
if (!built) failed++;
if (failed) { console.log(`${failed} check(s) failed`); process.exit(1); }
console.log('all barber checks passed');
