#!/usr/bin/env node
// Phase 151 — proves the item-shape validator catches bad shapes, and that every entity tagged
// `item` in the shipped fabric has a valid one.
//   node tools/check_item_shapes.js
'use strict';
const s = require('../fabric/gameplay/items/shape');
const fabric = require('../fabric/index');
const materials = Object.keys(require('../fabric/world/materials'));

let failed = 0;
function expect(label, problems, pattern) {
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
const item = (shape, relations) => ({ Fixture: { tags: ['item'], relations, fields: shape ? { shape: s.itemShape(shape) } : {} } });
const madeOf = (target) => ({ [target.toLowerCase()]: { name: target.toLowerCase(), kind: 'hasOne', target } });

const items = Object.fromEntries(Object.entries(fabric.entities).filter(([, e]) => (e.tags || []).includes('item')));
expect('the shipped fabric has 111 items (Phase 350: three lights and their blueprints; Phase 352: a truffle, bison wool and a hawk egg; Phase 338: a hoe, three seeds and three crops; 49 + 26 writings; Phase 341: a cooked fish; Phase 236: a stylist bench, its blueprint, scissors and six hair dyes; Phase 322: a rod and three fish; Phase 234: a raft, a boat, ferrite nails and the boatbuilding book; Phase 260: two inputs and five stone tools; Phase 268: seven stations and eight station blueprints; Phase 229: two hammers; Phase 332: the writing station and its blueprint)', Object.keys(items).length === 111 ? [] : ['count ' + Object.keys(items).length], null);
expect('every shipped item has a valid shape', s.shapeProblems(items, materials), null);

expect('a valid fixture passes', s.shapeProblems(item({ archetype: 'sword', parts: { blade: 'Ferrite', grip: 'Thornwood' } }), materials), null);
expect('an item with no shape fails', s.shapeProblems(item(null), materials), /has no shape/);
expect('archetype spaceship fails', s.shapeProblems(item({ archetype: 'spaceship', parts: { hull: 'Ferrite' } }), materials), /unknown archetype "spaceship"/);
expect('parts.blade naming a missing material fails', s.shapeProblems(item({ archetype: 'sword', parts: { blade: 'Unobtainium', grip: 'Thornwood' } }), materials), /missing material "Unobtainium"/);
const tool = (fields) => { const it = item({ archetype: 'ingot', parts: { body: 'Ferrite' } }); Object.assign(it.Fixture.fields, fields); return it; };
expect('an item used in the hand with no grip fails', s.shapeProblems(tool({ works: { defaultValue: { mine: 1 } } }), materials), /used in the hand but has no grip/);
expect('a weapon category with no grip fails', s.shapeProblems(tool({ equipmentCategory: { defaultValue: 'spear' } }), materials), /has no grip/);
expect('a worn category needs no grip', s.shapeProblems(tool({ equipmentCategory: { defaultValue: 'helmet' } }), materials), null);
const badGrip = (g) => { const it = item({ archetype: 'sword', parts: { blade: 'Ferrite', grip: 'Thornwood' } }); it.Fixture.fields.shape.defaultValue.grip = g; return it; };
expect('a grip with a bad face fails', s.shapeProblems(badGrip({ at: [0, 0, 0], tilt: 10, face: 'up', out: 0 }), materials), /grip.face/);
expect('a grip with a bad tilt fails', s.shapeProblems(badGrip({ at: [0, 0, 0], tilt: 400, face: 'out', out: 0 }), materials), /grip.tilt/);
expect('a grip point off the model fails', s.shapeProblems(badGrip({ at: [0, 9], tilt: 10, face: 'out', out: 0 }), materials), /grip.at/);
expect('a part outside the archetype fails', s.shapeProblems(item({ archetype: 'ingot', parts: { body: 'Ferrite', blade: 'Ferrite' } }), materials), /part "blade" is not in archetype/);
expect('a missing part fails', s.shapeProblems(item({ archetype: 'sword', parts: { blade: 'Ferrite' } }), materials), /part "grip" has no material/);
expect('a non-positive scale fails', s.shapeProblems(item({ archetype: 'ingot', parts: { body: 'Ferrite' }, scale: 0 }), materials), /scale/);
expect('a hasOne material no part draws fails', s.shapeProblems(item({ archetype: 'ingot', parts: { body: 'Ferrite' } }, madeOf('Veilsteel')), materials), /made of "Veilsteel"/);
expect('a hasOne material listed in unshown passes', s.shapeProblems(item({ archetype: 'ingot', parts: { body: 'Ferrite' }, unshown: ['Veilsteel'] }, madeOf('Veilsteel')), materials), null);
expect('an unshown material that a part draws fails', s.shapeProblems(item({ archetype: 'ingot', parts: { body: 'Ferrite' }, unshown: ['Ferrite'] }), materials), /unshown "Ferrite" is drawn/);
expect('validateShapes throws on a bad item', (() => { try { s.validateShapes(item(null), materials); return []; } catch (e) { return [e.message]; } })(), /no shape/);

process.exit(failed ? 1 : 0);
