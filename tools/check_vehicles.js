#!/usr/bin/env node
// Phase 234 — proves the vehicle validator rejects bad tables: a vehicle with no seats or too many, a speed under
// swimming speed (or over the cap), a draft of 0 or too deep, a durability of 0, an unknown tier, an item that is not
// a vehicle or does not exist, a recipe that does not output the item, a technology that does not unlock the recipe,
// two vehicles sharing an item, a vehicle item with no row, a refusal that is not a locale key, a missing refusal,
// a tier that is not the highest skill guard of its recipe, a durability that is not its item's, and an ownership,
// input, beach or pick-up policy that is not the one the runtime implements. Then checks the shipped data, that every
// label and refusal key exists with non-empty `en` and `pt_BR` text in locale/ui.csv, and that the raft, boat, nails
// and boatbuilding names are in locale/content.csv.
//   node tools/check_vehicles.js
'use strict';
const fs = require('fs');
const path = require('path');
const r = require('../fabric/gameplay/vehicles');
let failed = 0;
function report(label, ok, detail) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(detail)}`);
  if (!ok) failed++;
}
const refs = r.vehiclesRefs();
// The swimming speed is read from the table, so the message pattern follows it (the dot is escaped).
const swim = String(r.vehiclesData().swimSpeed).replace(/\./g, '\\.');
function expect(label, mutate, pattern) {
  const d = r.vehiclesData();
  mutate(d, refs);
  const problems = r.vehiclesProblems(d, refs);
  report(label, pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p)), problems.slice(0, 6));
}

expect('the shipped table is valid', () => {}, null);

// Seats: a vehicle carries at least one and at most eight, whole.
expect('a raft with no seats fails', (d) => { d.vehicles.raft.seats = 0; }, /raft: seats must be an integer from 1 to 8/);
expect('a boat with 2.5 seats fails', (d) => { d.vehicles.boat.seats = 2.5; }, /boat: seats must be an integer from 1 to 8/);
expect('a raft with 9 seats fails', (d) => { d.vehicles.raft.seats = 9; }, /raft: seats must be an integer from 1 to 8/);

// Speed: faster than swimming, and at most the cap.
expect('a raft as fast as swimming fails', (d) => { d.vehicles.raft.waterSpeed = d.swimSpeed; }, new RegExp(`raft: waterSpeed must be faster than swimming \\(${swim} m/s\\)`));
expect('a raft at 1 m/s fails', (d) => { d.vehicles.raft.waterSpeed = 1; }, /raft: waterSpeed must be faster than swimming/);
expect('a boat over the speed cap fails', (d) => { d.vehicles.boat.waterSpeed = 16; }, /boat: waterSpeed must be at most 15/);

// Draft: the depth the vehicle needs.
expect('a draft of 0 fails', (d) => { d.vehicles.raft.draftMetres = 0; }, /raft: draftMetres must be above 0 and at most 3/);
expect('a draft of 5 fails', (d) => { d.vehicles.boat.draftMetres = 5; }, /boat: draftMetres must be above 0 and at most 3/);

// Durability, wear, tier.
expect('a durability of 0 fails', (d) => { d.vehicles.raft.durability = 0; }, /raft: durability must be a positive integer/);
expect('negative wear fails', (d) => { d.vehicles.boat.wearPerKm = -1; }, /boat: wearPerKm must be 0 or more/);
expect('an unknown tier fails', (d) => { d.vehicles.boat.tier = 'legendary'; }, /boat: tier must be one of/);
expect('a boat at novice tier fails (tier/guard mismatch)', (d) => { d.vehicles.boat.tier = 'novice'; },
  /boat: tier novice does not match recipe RecipeBoat's highest skill guard \(journeyman\)/);

// Item, recipe, technology.
expect('an unknown item fails', (d) => { d.vehicles.raft.item = 'NoSuchItem'; }, /raft: item "NoSuchItem" is not an item/);
expect('an item not tagged vehicle fails', (d) => { d.vehicles.raft.item = 'ThornwoodPlank'; }, /raft: item "ThornwoodPlank" is not tagged vehicle/);
expect('a recipe not outputting the item fails', (d) => { const t = d.vehicles.raft.recipe; d.vehicles.raft.recipe = d.vehicles.boat.recipe; d.vehicles.boat.recipe = t; },
  /raft: recipe RecipeBoat does not output Raft/);
expect('a technology not unlocking the recipe fails', (d) => { d.vehicles.raft.technology = 'TechAlchemy'; }, /raft: technology TechAlchemy does not unlock RecipeRaft/);
expect('two vehicles sharing an item fails', (d) => { d.vehicles.boat.item = 'Raft'; }, /share item Raft/);
expect('a raft with a durability the item does not have fails', (d) => { d.vehicles.raft.durability = 999; },
  /raft: durability 999 does not match item Raft \(200\)/);
expect('a vehicle item with no row fails', (d) => { delete d.vehicles.boat; }, /Boat is tagged vehicle but has no row/);

// Water and board reach.
expect('a board reach of 0 fails', (d) => { d.boardReachMetres = 0; }, /boardReachMetres must be above 0 and at most 8/);

// Policies the runtime implements as they are.
expect('an ownership of anyone fails', (d) => { d.ownership = 'anyone'; }, /ownership must be "structure"/);
expect('a beach of drift fails', (d) => { d.beach = 'drift'; }, /beach must be "stop"/);
expect('an input other than mount fails', (d) => { d.input = 'teleport'; }, /input must be "mount"/);
expect('a pick-up that drops the item fails', (d) => { d.pickUp = 'destroy'; }, /pickUp must be "item"/);
expect('a persist list without heading fails', (d) => { d.persist = d.persist.filter((f) => f !== 'heading'); }, /persist must include heading/);
expect('a persist list without durability fails', (d) => { d.persist = d.persist.filter((f) => f !== 'durability'); }, /persist must include durability/);

// Locale keys: a refusal is a key, never prose, and every required refusal is named.
expect('a refusal that is prose fails', (d) => { d.refusals.full = 'Boat full'; }, /refusals\.full "Boat full" is not a locale key/);
expect('a missing refusal fails', (d) => { delete d.refusals.full; }, /refusals has no full/);
expect('a label that is prose fails', (d) => { d.labels.board = 'Board'; }, /labels\.board "Board" is not a locale key/);

// The shipped data.
const d = r.vehiclesData();
report('the raft is slower than the boat and both are faster than swimming',
  d.vehicles.raft.waterSpeed < d.vehicles.boat.waterSpeed && d.vehicles.raft.waterSpeed > d.swimSpeed, d.vehicles);
report('the boat carries more and needs deeper water than the raft',
  d.vehicles.boat.seats > d.vehicles.raft.seats && d.vehicles.boat.draftMetres > d.vehicles.raft.draftMetres, d.vehicles);

// Every label and refusal is in the UI catalog, in English and Brazilian Portuguese.
const root = path.join(__dirname, '..');
function parseCsv(text) {
  const rows = [];
  let row = [], field = '', quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"') quoted = true;
    else if (c === ',') { row.push(field); field = ''; }
    else if (c === '\n' || (c === '\r' && text[i + 1] === '\n')) {
      if (c === '\r') i++;
      row.push(field); rows.push(row); row = []; field = '';
    } else field += c;
  }
  if (field !== '' || row.length) { row.push(field); rows.push(row); }
  return rows;
}
const ui = parseCsv(fs.readFileSync(path.join(root, 'locale/ui.csv'), 'utf8'));
const [header, ...body] = ui;
const col = { en: header.indexOf('en'), pt: header.indexOf('pt_BR') };
const byKey = new Map(body.filter((row) => row.length > 1).map((row) => [row[0], row]));
const keys = [...Object.values(r.LABELS), ...Object.values(r.REFUSALS)];
for (const k of keys) {
  const row = byKey.get(k);
  const ok = !!row && col.en >= 0 && col.pt >= 0 && (row[col.en] || '').trim() !== '' && (row[col.pt] || '').trim() !== '';
  report(`ui.csv has ${k} in en and pt_BR`, ok, row || 'missing');
}

// The names a player reads for the boats, in both shipped locales (locale/content.csv).
const content = parseCsv(fs.readFileSync(path.join(root, 'locale/content.csv'), 'utf8'));
const [cHeader, ...cBody] = content;
const cEn = cHeader.indexOf('en');
const cPt = cHeader.indexOf('pt_BR');
const contentRows = new Map(cBody.filter((row) => row.length > 1).map((row) => [row[0], row]));
for (const k of ['item.Raft.name', 'item.Boat.name', 'item.FerriteNails.name', 'tech.TechBoatbuilding.name']) {
  const row = contentRows.get(k);
  const ok = !!row && cEn >= 0 && cPt >= 0 && (row[cEn] || '').trim() !== '' && (row[cPt] || '').trim() !== '';
  report(`content.csv has ${k} in en and pt_BR`, ok, row || 'missing');
}

console.log(failed ? `${failed} check(s) failed` : 'vehicle validation rejects bad tables and the catalog has every key');
process.exit(failed ? 1 : 0);
