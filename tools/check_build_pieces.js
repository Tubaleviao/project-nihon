#!/usr/bin/env node
// Phase 402 — proves the build-piece validator rejects bad tables: a piece with no cells, one over the cap, a doorway the
// player does not fit through, a missing kind, a shelter that costs too much; the shipped table passes.
//   node tools/check_build_pieces.js
'use strict';
const b = require('../fabric/gameplay/build_pieces');
const refs = b.buildPiecesRefs();
let failed = 0;
function expect(label, mutate, pattern) {
  const d = b.buildPiecesData();
  const r = JSON.parse(JSON.stringify(refs));
  mutate(d, r);
  const problems = b.buildPiecesProblems(d, r);
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p));
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`);
  if (!ok) failed++;
}
expect('the shipped table is valid', () => {}, null);
expect('a piece with no height fails', (d) => { d.pieces.wall.steps = 0; }, /wall has no cells/);
expect('a piece with no width fails', (d) => { delete d.pieces.floor.width; }, /floor has no cells/);
expect('an opening that takes the whole wall fails', (d) => { d.pieces.doorway.opening = { from: 0, width: 4, steps: 20 }; }, /doorway has no cells/);
expect('a wall over the cap fails', (d) => { d.pieces.wall.width = 5; }, /wall can take 140 cells, over maxCells 128/);
expect('a fill down over the cap fails', (d) => { d.pieces.wall.fillDown = 13; }, /wall can take 132 cells/);
expect('a negative fill fails', (d) => { d.pieces.wall.fillDown = -1; }, /fillDown must be/);
expect('a doorway too low for the player fails', (d) => { d.pieces.doorway.opening.steps = 15; }, /1\.875 m, too small for the player/);
expect('a doorway too narrow for the player fails', (d) => { d.pieces.doorway.opening.width = 1; }, /0\.5 x 2 m, too small/);
expect('an opening past the edge fails', (d) => { d.pieces.doorway.opening.from = 3; }, /opening does not fit/);
expect('an unknown kind fails', (d) => { d.pieces.roof.kind = 'dome'; }, /"dome" is not one of/);
expect('no roof fails', (d) => { delete d.pieces.roof; }, /no piece of kind roof/);
expect('an unknown key fails', (d) => { d.pieces.wall.colour = 'red'; }, /wall\.colour is not a piece key/);
expect('a block of two slabs fails', (d) => { d.pieces.block.steps = 2; }, /block must be one slab/);
expect('a zero cap fails', (d) => { d.maxCells = 0; }, /maxCells must be/);
expect('no gap between pieces fails', (d) => { d.minGapMs = 0; }, /minGapMs must be/);
expect('a bad player size fails', (d) => { d.playerFit = {}; }, /playerFit must be/);
expect('a shelter over its cost fails', (d) => { d.shelter.maxItems = 20; }, /costs 32 Thornwood, over maxItems 20/);
expect('wood counted by the slab makes the shelter too dear', (d, r) => { delete r.unitVolume.overrides.Thornwood; }, /costs 256 Thornwood/);
expect('a shelter of an unknown piece fails', (d) => { d.shelter.pieces.tent = 1; }, /shelter\.pieces\.tent/);
expect('a shelter of an unknown material fails', (d) => { d.shelter.material = 'Paper'; }, /shelter must be/);
if (failed) { console.error(`${failed} build-piece check(s) failed`); process.exit(1); }
console.log('build-piece checks passed');
