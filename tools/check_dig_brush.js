#!/usr/bin/env node
// Phase 300 — proves the dig-brush validator rejects bad tables: a radius over the cap or not positive, an unknown
// shape, a cut material that does not exist, a digging tool with no brush, a brush for an unknown item, a bad unit
// volume; Phase 301: an unknown op, a shaping op on a pick or hands, a fill material that is not loose natural ground;
// the shipped table passes.
//   node tools/check_dig_brush.js
'use strict';
const b = require('../fabric/gameplay/dig_brushes');
const refs = b.digBrushesRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = b.digBrushesData();
  const r = JSON.parse(JSON.stringify(refs));
  mutate(d, r);
  const problems = b.digBrushesProblems(d, r);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a radius over the cap fails', (d) => { d.brushes.StoneShovel.radius = d.radiusCap + 0.1; }, /StoneShovel\.radius .* over radiusCap/);
expect('a zero radius fails', (d) => { d.brushes.hands.radius = 0; }, /hands\.radius must be > 0/);
expect('an unknown shape fails', (d) => { d.brushes.StonePick.shape = 'cone'; }, /StonePick\.shape "cone"/);
expect('a cut material that does not exist fails', (d) => { d.brushes.StonePick.cuts.push('Unobtainium'); }, /cuts "Unobtainium" is not a natural terrain material/);
expect('an empty cuts list fails', (d) => { d.brushes.hands.cuts = []; }, /hands\.cuts must list/);
expect('a digging tool with no brush fails', (d) => { delete d.brushes.FerritePick; }, /FerritePick is a digging tool with no brush/);
expect('a brush for an unknown item fails', (d) => { d.brushes.Spoon = { shape: 'sphere', radius: 0.4, cuts: ['Soil'] }; }, /brushes\.Spoon is not a digging tool/);
expect('no hands brush fails', (d) => { delete d.brushes.hands; }, /brushes\.hands is missing/);
expect('a zero unit volume fails', (d) => { d.unitVolume.default = 0; }, /unitVolume\.default must be > 0/);
expect('an override for an unknown material fails', (d) => { d.unitVolume.overrides.Mud = 0.1; }, /overrides\.Mud is not a natural terrain material/);
expect('an override for a made material fails', (d) => { d.unitVolume.overrides.Concrete = 0.25; }, /overrides\.Concrete is not a natural terrain material/);
expect('a wood override of any size over zero is allowed (Phase 402)', (d) => { d.unitVolume.overrides.Thornwood = 0.125; }, null);
expect('a zero cap fails', (d) => { d.radiusCap = 0; }, /radiusCap must be/);
expect('a pick cutting Concrete fails', (d) => { d.brushes.StonePick.cuts.push('Concrete'); }, /cuts "Concrete" is not a natural/);
expect('a pick cutting wood fails', (d) => { d.brushes.StonePick.cuts.push('Thornwood'); }, /cuts "Thornwood" is not a natural/);
expect('a shovel cutting stone fails', (d) => { d.brushes.StoneShovel.cuts.push('Ashite'); }, /StoneShovel\.cuts "Ashite" is beyond a shovel/);
expect('hands cutting an ore metal fails', (d) => { d.brushes.hands.cuts.push('Ferrite'); }, /hands\.cuts "Ferrite" is beyond a hands/);
expect('hands missing a biome soil fails', (d) => { d.brushes.hands.cuts = d.brushes.hands.cuts.filter((m) => m !== 'Soil'); }, /hands\.cuts misses "Soil"/);
expect('a pick missing a rock fails', (d) => { d.brushes.StonePick.cuts = d.brushes.StonePick.cuts.filter((m) => m !== 'Voidite'); }, /StonePick\.cuts misses "Voidite"/);
expect('a duplicate cut fails', (d) => { d.brushes.hands.cuts.push('Soil'); }, /lists "Soil" twice/);
expect('a null brush fails without throwing', (d) => { d.brushes.hands = null; }, /hands must be an object/);
expect('an unknown brush key fails', (d) => { d.brushes.hands.speed = 2; }, /hands\.speed is not a brush key/);
expect('a negative blend fails', (d) => { d.blend = -1; }, /blend must be/);
expect('a NaN blend fails', (d) => { d.blend = NaN; }, /blend must be/);
expect('a negative override fails', (d) => { d.unitVolume.overrides.Soil = -1; }, /overrides\.Soil must be > 0/);
expect('minRadius at the cap fails', (d) => { d.minRadius = d.radiusCap; }, /minRadius must be under radiusCap/);
expect('a radius under minRadius fails', (d) => { d.brushes.hands.radius = d.minRadius / 2; }, /hands\.radius .* under minRadius/);
expect('a zero skill step fails', (d) => { d.skillRadiusPerTier = 0; }, /skillRadiusPerTier must be/);
// Phase 301 — ground ops.
expect('the shovel can do every op', (d) => { d.brushes.StoneShovel.ops = ['dig', 'fill', 'flatten', 'smooth']; }, null);
{
  const t = b.digBrushesData().brushes;
  const roles = b.digBrushesRefs().roles;
  let ok = true;
  for (const [name, br] of Object.entries(t)) {
    const want = roles[name] === 'shovel' ? ['dig', 'fill', 'flatten', 'smooth'] : ['dig'];
    if (JSON.stringify([...br.ops].sort()) !== JSON.stringify([...want].sort())) { ok = false; console.log(`FAIL ${name} ops ${br.ops}`); }
  }
  console.log(`${ok ? 'ok  ' : 'FAIL'} the real table: shovels have all four ops, picks and hands only dig`);
  if (!ok) failed++;
}
// Phase 370 — the items one dig gives are capped per tool category.
expect('soil counted by the slab floods the pack and fails', (d) => { delete d.unitVolume.overrides.Soil; }, /StoneShovel gives 56\.5 Soil a dig at 0\.75 m, over maxItemsPerDig 2 \(novice\)/);
expect('a larger shovel radius over the cap fails', (d) => { d.brushes.StoneShovel.radius = 1.0; }, /StoneShovel gives .* over maxItemsPerDig 2 \(novice\)/);
expect('a larger radiusCap over the cap fails', (d) => { d.radiusCap = 2.0; }, /StoneShovel gives .* a dig at 2 m, over maxItemsPerDig 10 \(cap\)/);
expect('a larger pick radius over the cap fails', (d) => { d.brushes.StonePick.radius = 0.6; }, /StonePick gives .* over maxItemsPerDig 17 \(novice\)/);
expect('a category with no cap fails', (d) => { delete d.maxItemsPerDig.shovel; }, /maxItemsPerDig\.shovel must be/);
expect('an unknown op fails', (d) => { d.brushes.StoneShovel.ops.push('tamp'); }, /ops "tamp" is not one of/);
expect('a missing ops list fails', (d) => { delete d.brushes.hands.ops; }, /hands\.ops must be a list/);
expect('a duplicate op fails', (d) => { d.brushes.StoneShovel.ops.push('fill'); }, /ops lists "fill" twice/);
expect('a tool with no dig op fails', (d) => { d.brushes.StoneShovel.ops = ['fill']; }, /StoneShovel\.ops must include dig/);
expect('a pick that fills fails', (d) => { d.brushes.StonePick.ops.push('fill'); }, /StonePick\.ops "fill" is beyond a pick/);
expect('hands that flatten fail', (d) => { d.brushes.hands.ops.push('flatten'); }, /hands\.ops "flatten" is beyond bare hands/);
expect('a fill material that is not natural fails', (d) => { d.fillMaterials.push('Concrete'); }, /fillMaterials "Concrete" is not a natural terrain material/);
expect('a fill material that is stone fails', (d) => { d.fillMaterials.push('Ashite'); }, /fillMaterials "Ashite" is not loose ground/);
expect('Grass is not a fill material', (d) => { d.fillMaterials.push('Grass'); }, /fillMaterials "Grass" is not loose ground/);
expect('no fill materials fails', (d) => { d.fillMaterials = []; }, /fillMaterials must list/);
expect('a zero shapeSeconds fails', (d) => { d.shapeSeconds = 0; }, /shapeSeconds must be/);
expect('a shovel with only dig fails', (d) => { d.brushes.StoneShovel.ops = ['dig']; }, /StoneShovel\.ops must include fill/);
expect('a shovel missing smooth fails', (d) => { d.brushes.StoneShovel.ops = ['dig', 'fill', 'flatten']; }, /StoneShovel\.ops must include smooth/);
expect('a pick that smooths fails', (d) => { d.brushes.StonePick.ops.push('smooth'); }, /StonePick\.ops "smooth" is beyond a pick/);
expect('an unknown tool item gives a clear message', (d, r) => { d.brushes.Spoon = { shape: 'sphere', radius: 0.4, cuts: ['Soil'], ops: ['dig', 'fill'] }; }, /Spoon\.ops "fill" is beyond an unknown tool/);
expect('a duplicate fill material fails', (d) => { d.fillMaterials = ['Soil', 'Soil']; }, /fillMaterials lists "Soil" twice/);
expect('fillMaterials not an array fails', (d) => { d.fillMaterials = 'Soil'; }, /fillMaterials must list/);
expect('smoothMaxSteps 0 fails', (d) => { d.smoothMaxSteps = 0; }, /smoothMaxSteps must be/);
expect('a string smoothMaxSteps fails', (d) => { d.smoothMaxSteps = '2'; }, /smoothMaxSteps must be/);
expect('smoothMaxSteps 5 fails', (d) => { d.smoothMaxSteps = 5; }, /smoothMaxSteps must be/);
expect('flattenToleranceSteps 0 fails', (d) => { d.flattenToleranceSteps = 0; }, /flattenToleranceSteps must be/);
expect('flattenToleranceSteps 5 fails', (d) => { d.flattenToleranceSteps = 5; }, /flattenToleranceSteps must be/);
expect('a fractional smoothMaxSteps fails', (d) => { d.smoothMaxSteps = 0.5; }, /smoothMaxSteps must be/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all dig-brush checks passed');
