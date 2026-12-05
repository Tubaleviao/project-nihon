#!/usr/bin/env node
// Phase 271 — proves the skill-wheel validator rejects bad tables: affinities that sum to neither 0 nor 1, an
// unknown profession, two nodes for one skill, a shared or missing icon, a missing node, a depth that does not
// pass a required skill; the shipped table passes.
//   node tools/check_skill_wheel.js
'use strict';
const w = require('../fabric/gameplay/skill_wheel');
const refs = w.skillWheelRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = w.skillWheelData();
  mutate(d);
  const problems = w.skillWheelProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('affinities summing to 0.5 fail', (d) => { d.nodes.Smithing.affinity = { Blacksmith: 0.5 }; }, /sum to 0.5, not 0 or 1/);
expect('affinities summing to 1.4 fail', (d) => { d.nodes.Smithing.affinity = { Blacksmith: 0.7, Warrior: 0.7 }; }, /not 0 or 1/);
expect('an unknown profession fails', (d) => { d.nodes.Smithing.affinity = { Wizard: 1 }; }, /unknown profession Wizard/);
expect('a tier with nothing unlocked fails', (d) => { d.nodes.Smithing.tiers.novice = null; }, /tier novice unlocks nothing/);
expect('a skill with no affinity is valid', (d) => { d.nodes.Smithing.affinity = {}; }, null);
expect('two nodes for one skill fail', (d) => { d.nodes['Smithing:master'] = { ...d.nodes.Smithing, icon: 'icons/skills/Other.png.raw' }; }, /two nodes for one skill|node id must be its skill/);
expect('two skills with one icon key fail', (d) => { d.nodes.Mining.icon = d.nodes.Smithing.icon; }, /icon .* is shared with/);
expect('a node with no icon fails', (d) => { d.nodes.Mining.icon = ''; }, /no icon key/);
expect('a skill with no node fails', (d) => { delete d.nodes.Mining; }, /Mining: skill has no wheel node/);
expect('a depth that does not pass a required skill fails', (d) => {
  const n = Object.values(d.nodes).find((x) => x.requires.length && Object.keys(x.affinity).length)
  n.depth = 0
}, /depth does not grow past required skill/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all skill-wheel checks passed');
