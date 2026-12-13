#!/usr/bin/env node
// Phase 227 — proves the identity-and-portability validator rejects bad tables: technology, inventory, equipment,
// owned structures (and every other field won in a world) marked portable; a character field left unmarked or one
// that is not a character field; an import policy that defaults to anything but local; a progress delta carrying
// world-bound progress; a cosmetic that can be traded, dropped, stored, stacked, looted or gifted; a
// PlayerKeyIdentity decision with no chosen algorithm, a tag outside the known list (chosen, accepted or in a
// place), and a signature placed in the status answer that is larger than ServerStatus.ANSWER_SIZE's budget.
// Then checks the shipped data, and that the status-answer layout matches src/networking/server_status.gd.
//   node tools/check_portability.js
'use strict';
const fs = require('fs');
const path = require('path');
const m = require('../fabric/gameplay/portability');
let failed = 0;
function report(label, ok, detail) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(detail)}`);
  if (!ok) failed++;
}
function expect(label, mutate, pattern) {
  const d = m.portabilityData();
  mutate(d);
  const problems = m.portabilityProblems(d);
  report(label, pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p)), problems.slice(0, 6));
}

expect('the shipped data is valid', () => {}, null);

// ── Portability: what is won in a world stays there.
for (const f of ['research', 'inventory', 'equipment', 'ownedStructures', 'booksLearned', 'clanMembership', 'spawnBed', 'position', 'spawnPoint']) {
  expect(`${f} marked portable fails`, (d) => { d.portability[f] = 'portable'; }, new RegExp(`^${f} is portable`));
}
expect('a character field left unmarked fails', (d) => { delete d.portability.titles; }, /portability has no titles/);
expect('a field that is not the character\'s fails', (d) => { d.portability.friendCode = 'world_bound'; }, /portability\.friendCode is not a character field/);
expect('a mark that is neither fails', (d) => { d.portability.titles = 'sometimes'; }, /portability\.titles: "sometimes" is not portable or world_bound/);
expect('marking titles portable is allowed (a design choice, not a rule)', (d) => { d.portability.titles = 'portable'; }, null);

// ── Import policy.
expect('an open default fails', (d) => { d.import.defaultPolicy = 'open'; }, /import\.defaultPolicy must be "local"/);
expect('a trusted default fails', (d) => { d.import.defaultPolicy = 'trusted'; }, /import\.defaultPolicy must be "local"/);
expect('an unknown policy list fails', (d) => { d.import.policies.push('everyone'); }, /import\.policies must be/);
expect('an unbounded import fails', (d) => { delete d.import.bounds.maxDeltas; }, /import\.bounds\.maxDeltas must be a positive integer/);
expect('a zero XP cap fails', (d) => { d.import.bounds.maxXpPerDelta = 0; }, /import\.bounds\.maxXpPerDelta must be a positive integer/);
expect('a daily cap under the delta cap fails', (d) => { d.import.bounds.maxXpPerKeyPerDay = 10; }, /maxXpPerKeyPerDay is under maxXpPerDelta/);
expect('a delta that carries inventory fails', (d) => { d.deltaFields.items = 'inventory'; }, /deltaFields carries inventory, which is world_bound/);
expect('a delta whose XP is world-bound fails', (d) => { d.portability.skillXp = 'world_bound'; }, /deltaFields carries skillXp, which is world_bound/);
expect('a delta with an extra field fails', (d) => { d.deltaFields.gold = 'integer'; }, /deltaFields\.gold is not a progress delta field/);
expect('a portability table that is not an object fails and still checks the import', (d) => { d.portability = null; d.import.defaultPolicy = 'open'; }, /import\.defaultPolicy must be "local"/);
expect('a stale characterFields list fails', (d) => { d.characterFields.pop(); }, /characterFields must be every field/);
expect('a delta missing its signature fails', (d) => { delete d.deltaFields.signature; }, /deltaFields has no signature/);

// ── Cosmetics are never items.
const cos = (extra) => (d) => { d.cosmetics.red_cape = { kind: 'skin', nameKey: 'cosmetic.red_cape.name', ...extra }; };
expect('a well-formed cosmetic is valid', cos({}), null);
expect('a tradable cosmetic fails', cos({ trade: true }), /cosmetics\.red_cape can trade/);
expect('a droppable cosmetic fails', cos({ drop: true }), /cosmetics\.red_cape can drop/);
expect('a cosmetic stored in a chest fails', cos({ chest: true }), /cosmetics\.red_cape can be stored in a chest/);
expect('a stackable cosmetic fails', cos({ stack: true }), /cosmetics\.red_cape can stack/);
expect('a lootable cosmetic fails', cos({ loot: true }), /cosmetics\.red_cape can loot/);
expect('a giftable cosmetic fails', cos({ gift: true }), /cosmetics\.red_cape can gift/);
expect('a cosmetic named in prose fails', cos({ nameKey: 'Red Cape' }), /cosmetics\.red_cape\.nameKey must be the locale key/);
expect('a cosmetic of an unknown kind fails', cos({ kind: 'mount' }), /cosmetics\.red_cape\.kind "mount" is not one of/);
expect('a cosmetic with an unknown field fails', cos({ damage: 3 }), /cosmetics\.red_cape\.damage is not a cosmetic field/);
for (const a of m.COSMETIC_ACTIONS) {
  expect(`a rule allowing ${a} fails`, (d) => { d.cosmeticRules[a] = true; }, new RegExp(`cosmeticRules\\.${a} must be false`));
}

// ── The key algorithm.
expect('no chosen algorithm fails', (d) => { delete d.identity.algorithm; }, /the decision chose no algorithm/);
expect('an empty chosen algorithm fails', (d) => { d.identity.algorithm = ''; }, /the decision chose no algorithm/);
expect('a chosen tag outside the known list fails', (d) => { d.identity.algorithm = 'ecdsa256'; d.identity.accepted = ['ecdsa256']; }, /identity\.algorithm "ecdsa256" is not a known algorithm tag/);
expect('an accepted tag outside the known list fails', (d) => { d.identity.accepted.push('dsa'); }, /identity\.accepted: "dsa" is not a known algorithm tag/);
expect('a place with an unknown tag fails', (d) => { d.identity.places.joinAnswer = 'sphincs'; }, /identity\.places\.joinAnswer: "sphincs" is not a known algorithm tag/);
expect('a malformed tag in the known list fails', (d) => { d.algorithms['Ed-25519'] = { ...d.algorithms.ed25519 }; }, /algorithm tag "Ed-25519" must be lower-case/);
expect('accepted without the chosen tag fails', (d) => { d.identity.accepted = ['rsa3072']; }, /identity\.accepted must include the chosen algorithm/);
expect('a player key that needs the native library fails', (d) => { d.identity.algorithm = 'mldsa65'; d.identity.accepted = ['mldsa65']; }, /cannot run without the native library/);
expect('a classical long-lived key fails', (d) => { d.identity.longLived = 'ed25519'; }, /identity\.longLived "ed25519" must be post-quantum/);
expect('a hybrid with an unknown part fails', (d) => { d.algorithms['ed25519+falcon512'] = { publicKeyBytes: 1, signatureBytes: 1, postQuantum: true, dependency: 'native', withoutNative: 'unavailable', parts: ['ed25519', 'falcon512'] }; }, /part falcon512 is not a known algorithm/);
expect('a hybrid whose signature is not both parts fails', (d) => { d.algorithms['ed25519+mldsa65'].signatureBytes = 3309; }, /signatureBytes must be its parts' sum/);
expect('a null algorithm entry is reported, not a crash', (d) => { d.algorithms.ed25519 = null; }, /algorithms\.ed25519 must be an object/);
expect('a null algorithm entry is not a known chosen tag', (d) => { d.algorithms.ed25519 = null; }, /identity\.algorithm "ed25519" is not a known algorithm tag/);
expect('a null long-lived entry is reported, not a crash', (d) => { d.algorithms['ed25519+mldsa65'] = null; }, /identity\.longLived "ed25519\+mldsa65" is not a known algorithm tag/);
expect('a malformed status answer is reported, not a crash', (d) => { d.statusAnswer = null; }, /statusAnswer must give size/);
expect('an unknown keygen fails', (d) => { d.algorithms.ed25519.keygen = 'instant'; }, /algorithms\.ed25519\.keygen must be one of/);
expect('a hybrid keygen faster than its slowest part fails', (d) => { d.algorithms.ed25519.keygen = 'slow'; }, /keygen must be slow, its slowest part's/);
expect('a host grant not signed with the host key fails', (d) => { d.identity.places.hostGrant = 'ed25519+mldsa65'; }, /hostGrant must be the host key's algorithm/);
expect('a 4-byte signed status nonce fails', (d) => { d.statusAnswer.nonceBytes = 4; }, /statusAnswer\.nonceBytes must be at least 16/);
expect('a status answer without the tag byte counted fails', (d) => { delete d.statusAnswer.tagBytes; }, /statusAnswer must give size/);
expect('an unknown place fails', (d) => { d.identity.places.chat = 'ed25519'; }, /identity\.places\.chat is not a known place/);
expect('a missing place fails', (d) => { delete d.identity.places.progressDelta; }, /identity\.places has no progressDelta/);

// The status answer's budget: an RSA or ML-DSA signature cannot ride there; Ed25519 can.
expect('an RSA-3072 signature in the status answer fails', (d) => { d.identity.places.statusAnswer = 'rsa3072'; }, /a rsa3072 signature is 384 bytes, over the status answer's \d+-byte budget/);
expect('an ML-DSA-65 signature in the status answer fails', (d) => { d.identity.places.statusAnswer = 'mldsa65'; }, /a mldsa65 signature is 3309 bytes, over the status answer's/);
expect('a hybrid signature in the status answer fails', (d) => { d.identity.places.statusAnswer = 'ed25519+mldsa65'; }, /over the status answer's/);
expect('a smaller answer that no longer fits Ed25519 fails', (d) => { d.statusAnswer.size = 140; }, /a ed25519 signature is 64 bytes, over the status answer's 40-byte budget/);
expect('an ML-DSA signature in the join answer is allowed', (d) => { d.identity.places.joinAnswer = 'mldsa65'; }, null);
expect('a join message without the host fingerprint fails', (d) => { d.identity.joinMessage = ['join', 'nonce']; }, /identity\.joinMessage must be join \| hostFingerprint \| nonce \| dtlsCertHash/);
expect('a join message without the DTLS certificate hash fails', (d) => { d.identity.joinMessage = ['join', 'hostFingerprint', 'nonce']; }, /identity\.joinMessage must be join \| hostFingerprint \| nonce \| dtlsCertHash/);
expect('a grant not signed with the long-lived key fails', (d) => { d.identity.places.cosmeticGrant = 'ed25519'; }, /cosmeticGrant must use the long-lived algorithm/);
expect('a private key outside user:// fails', (d) => { d.identity.privateKey = 'res://identity/'; }, /identity\.privateKey must live under user:\/\//);
expect('a short nonce fails', (d) => { d.identity.nonceBytes = 4; }, /identity\.nonceBytes must be an integer of at least 16/);
expect('a migration that keeps the cached id fails', (d) => { d.identity.migration = 'keepCachedId'; }, /identity\.migration must be "bindOnFirstKey"/);

// ── The shipped data.
const d = m.portabilityData();
report('RSA-3072 key generation is recorded as slow', d.algorithms.rsa3072.keygen === 'slow', d.algorithms.rsa3072);
report('the chosen algorithm is ed25519 and hosts accept it', d.identity.algorithm === 'ed25519' && d.identity.accepted.includes('ed25519'), d.identity);
report('long-lived keys are hybrid and post-quantum', d.algorithms[d.identity.longLived].postQuantum && d.identity.longLived.includes('+'), d.identity.longLived);
report('every character field of CharacterRoster is marked', m.CHARACTER_FIELDS.every((f) => Object.hasOwn(d.portability, f)), d.portability);
report('only name, body, skills and skill XP travel',
  JSON.stringify(Object.keys(d.portability).filter((f) => d.portability[f] === 'portable').sort()) === JSON.stringify(['body', 'name', 'skillXp', 'skills']),
  d.portability);
report('the import default is local', d.import.defaultPolicy === 'local', d.import);
report('the catalogue holds no cosmetic yet (Phase 231 adds them)', Object.keys(d.cosmetics).length === 0, d.cosmetics);

// The status-answer layout must match the code: ANSWER_SIZE, the version cap and the offset of the first text.
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'src/networking/server_status.gd'), 'utf8');
const constOf = (name) => { const r = src.match(new RegExp(`^const ${name} := (\\d+)`, 'm')); return r ? Number(r[1]) : null; };
const answerSize = constOf('ANSWER_SIZE');
const versionMax = constOf('VERSION_MAX_BYTES');
const firstText = src.match(/_put_text\(b, (\d+), str\(info\.get\("game_version"/);
report('server_status.gd still has ANSWER_SIZE, VERSION_MAX_BYTES and the version text offset', answerSize !== null && versionMax !== null && firstText !== null, { answerSize, versionMax });
report(`statusAnswer.size is ServerStatus.ANSWER_SIZE (${answerSize})`, d.statusAnswer.size === answerSize, d.statusAnswer);
report(`statusAnswer.versionBytes is 1 + VERSION_MAX_BYTES (${versionMax})`, d.statusAnswer.versionBytes === 1 + versionMax, d.statusAnswer);
report('statusAnswer.headerBytes is where encode_answer writes the version text', firstText !== null && d.statusAnswer.headerBytes === Number(firstText[1]), d.statusAnswer);
report('the shipped budget is 92 bytes (105 less a tag byte and 12 more nonce bytes)', m.statusSignatureBudget(d.statusAnswer) === 92, d.statusAnswer);
report(`the shipped status-answer signature fits (${m.statusSignatureBudget(d.statusAnswer)}-byte budget)`,
  d.algorithms[d.identity.places.statusAnswer].signatureBytes <= m.statusSignatureBudget(d.statusAnswer), d.statusAnswer);

// PlayerIdentityModel is superseded by PlayerKeyIdentity.
const fabric = require('../fabric');
const ents = fabric.entities || {};
const status = (e) => e && e.fields && e.fields.status && e.fields.status.defaultValue;
report('PlayerIdentityModel is superseded', status(ents.PlayerIdentityModel) === 'superseded', ents.PlayerIdentityModel && ents.PlayerIdentityModel.fields);
report('PlayerKeyIdentity is accepted and supersedes it',
  status(ents.PlayerKeyIdentity) === 'accepted' && ents.PlayerKeyIdentity.fields.supersedes.defaultValue === 'PlayerIdentityModel', null);

if (failed) {
  console.error(`\n${failed} check(s) failed`);
  process.exit(1);
}
console.log('\nall identity and portability checks passed');
