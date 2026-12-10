#!/usr/bin/env node
// Phase 322 — proves the fishing validator rejects bad tables: a fish with no water kind, a fishing way without a
// rod (or with bare hands), a catch that is not a fish or does not stack, a water kind with no catches or a bad
// wait, an unknown water kind and a Fishing XP row that is missing all fail; the shipped fabric passes.
//   node tools/check_fishing.js
'use strict';
const f = require('../fabric/gameplay/fishing');
let failed = 0;
function expect(label, mutate, pattern) {
  const d = f.fishingData();
  const refs = JSON.parse(JSON.stringify(f.fishingRefs()));
  mutate(d, refs);
  const problems = f.fishingProblems(d, refs);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped fabric is valid', () => {}, null);
expect('a fish no water kind gives fails', (d) => { d.waters.sea.catches = [{ item: 'LakeCarp', weight: 1, quantity: [1, 1] }]; }, /SeaMackerel is a fish no water kind gives/);
expect('a fish with no water kind (every table emptied) fails', (d) => { for (const k of Object.keys(d.waters)) d.waters[k].catches = []; }, /is a fish no water kind gives/);
expect('a water kind with no table fails', (d) => { delete d.waters.lake; }, /waters\.lake is missing/);
expect('an unknown water kind fails', (d) => { d.waters.swamp = d.waters.lake; }, /"swamp" is not a water kind/);
expect('a fishing way with bare hands fails', (d, r) => { r.workWays.fish.bareHands = true; }, /allows bare hands/);
expect('a fishing way without a rod fails', (d, r) => { delete r.workWays.fish.ways[0].category; }, /must need the rod category/);
expect('a rod work that is not an Equipment work fails', (d) => { d.rodWork = 'angle'; }, /is not an Equipment work/);
expect('a catch that is not an item fails', (d) => { d.waters.river.catches[0].item = 'Ghostfish'; }, /Ghostfish is not an item/);
expect('a catch that is not a fish fails', (d) => { d.waters.river.catches[0].item = 'Branch'; }, /Branch is not a fish/);
expect('a catch that does not stack fails', (d, r) => { r.items.RiverTrout.stackable = false; }, /RiverTrout must stack/);
expect('a bad wait fails', (d) => { d.waters.river.wait = [9, 4]; }, /wait must be/);
expect('a bad quantity fails', (d) => { d.waters.sea.catches[0].quantity = [0, 1]; }, /quantity must be integers/);
expect('a zero weight fails', (d) => { d.waters.lake.catches[0].weight = 0; }, /needs a weight above 0/);
expect('no Fishing XP row fails', (d, r) => { delete r.gather.fish; }, /gather\.fish must grow Fishing/);
expect('nothing to cast with fails', (d, r) => { for (const it of Object.values(r.items)) delete it.works.fish; }, /no item can do fish/);
if (failed) { console.error(`${failed} check(s) failed`); process.exit(1); }
console.log('all fishing checks passed');
