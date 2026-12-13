const { defineEntity } = require('@newel/core')
const { OWNERSHIP } = require('./character_roster')

// Phase 227 — identity and portability, design only (the runtime is Phases 228, 299, 230 and 231). The owner's arc
// of 2026-11-07: a player can take a character into a friend's world, level up there and keep that progress at
// home, but only the character's KNOWLEDGE moves, and only as evidence the host can verify. That needs an identity
// that cannot be copied (a keypair, not a cached id), a table of what travels, a policy per world for what it
// imports, a signed record of progress, and cosmetics bound to the key.
//
// ── PlayerKeyIdentity (supersedes PlayerIdentityModel) ──
// ALGORITHMS     { <tag>: { publicKeyBytes, signatureBytes, postQuantum, keygen, dependency, withoutNative, parts? } }:
//                every algorithm the design knows. `keygen` is 'slow' when making a key takes seconds (RSA-3072
//                searches for primes), 'fast' otherwise. A tag is lower-case letters and digits; a hybrid is its parts
//                joined by '+', valid only when every part verifies. `dependency` is what the game needs to run
//                it: 'godot' (Godot's own Crypto) or 'native' (the GDExtension in native/). `withoutNative` is how a
//                build without the native library runs it: 'builtin' (Godot itself), 'gdscript' (a GDScript
//                reference, as native/README.md requires of every native class: slower, same bytes) or
//                'unavailable' (no practical GDScript version).
// IDENTITY       the decision. `algorithm` is the tag every player key and host key uses today; `accepted` is the
//                list of tags a host accepts (a host refuses any other, Phase 228); `longLived` is the tag for keys
//                that sign things players install or keep (the shop issuer of Phase 231, a future launcher's
//                release key): hybrid, post-quantum from the start. `places` says where a signature rides and with
//                which algorithm; a place in the status answer must fit STATUS_ANSWER's budget.
// STATUS_ANSWER  the signed status answer Phase 299 will send: `size` is ServerStatus.ANSWER_SIZE (the check reads
//                it from src/networking/server_status.gd), `headerBytes` the fixed fields before the texts,
//                `versionBytes` the game version (u8 length + VERSION_MAX_BYTES, also read from the code) and
//                `nameBytes` the world name kept in a signed answer (u8 length + up to 32 bytes: the full name is in
//                the signed registry entry), `tagBytes` the signature's algorithm tag and `nonceBytes` the signed
//                nonce (at least 16 bytes; the header's u32 is the first 4). What is left is the signature's budget. The answer never grows past
//                the padded query (no amplification), so an ML-DSA signature (3.3 KB) can never ride there.
// FINGERPRINT    the id a host stores for a key: '<tag>:' + lower-case hex SHA-256 of the raw public key bytes
//                (Godot's HashingContext has SHA-256). The short form shown to players is the first 16 hex digits.
//
// Why Ed25519: 64-byte signatures fit the status answer, which RSA-3072's 384 bytes cannot without tripling the
// answer and the query; keys are 32 bytes, so a roster, a registry entry and a progress delta stay small. It needs
// native code for speed, and a GDScript reference for a build without the native library (with its own SHA-512:
// HashingContext has none). Not post-quantum: a quantum computer threatens a signature only when it can forge one
// at the time of use, so a classical algorithm is acceptable today because every key, fingerprint and signature
// carries its tag: adding ML-DSA later is a new tag in ALGORITHMS and in a host's accepted list, not a migration of
// every save, roster and registry entry. Keys that sign things players keep are hybrid now (longLived).
//
// ── Portability ──
// PORTABILITY    { <character field>: 'portable' | 'world_bound' } for every field CharacterRoster.ownership gives
//                the character (Phase 226). Only knowledge travels: name, body (appearance), skills and their XP.
//                Everything won or built in a world stays there.
// MUST_STAY      fields that may never be portable: one world's economy would flood another's.
// IMPORT         the world import policy: 'local' (the default: every character starts from scratch, as today),
//                'trusted' (accepts progress signed by listed host keys) and 'open' (accepts progress signed by any
//                host; anyone can make a host key, so never the default). `bounds` caps one import (Phase 230).
// DELTA_FIELDS   the fields of a progress delta: what a host signs for the skill XP a character gained in its world.
//                Its XP field must be a portable field.
//
// ── Bound cosmetics ──
// COSMETIC_KINDS the kinds MonetizationRules permits: skin, emote, decoration, pet.
// COSMETIC_RULES what a cosmetic may do as an object: never, for each. A cosmetic is never an item: no stack, no
//                trade, no drop, no chest, no loot, no gift. It is bound to the owner key of its grant.
// COSMETICS      the catalogue: { <id>: { kind, nameKey } }; empty until Phase 231. A name is a locale key
//                (`cosmetic.<id>.name`), never prose.

const ALGORITHMS = {
  rsa3072:          { publicKeyBytes: 422,  signatureBytes: 384,  postQuantum: false, keygen: 'slow', dependency: 'godot',  withoutNative: 'builtin' },
  ed25519:          { publicKeyBytes: 32,   signatureBytes: 64,   postQuantum: false, keygen: 'fast', dependency: 'native', withoutNative: 'gdscript' },
  mldsa65:          { publicKeyBytes: 1952, signatureBytes: 3309, postQuantum: true,  keygen: 'fast', dependency: 'native', withoutNative: 'unavailable' },
  'ed25519+mldsa65': { publicKeyBytes: 1984, signatureBytes: 3373, postQuantum: true,  keygen: 'fast', dependency: 'native', withoutNative: 'unavailable', parts: ['ed25519', 'mldsa65'] },
}
const KEYGEN = ['fast', 'slow']
const DEPENDENCIES = ['godot', 'native']
const WITHOUT_NATIVE = ['builtin', 'gdscript', 'unavailable']
const TAG_RE = /^[a-z0-9]+(\+[a-z0-9]+)*$/

// Where a signature rides. `status` is the only place with a size budget (STATUS_ANSWER); the others are sent once
// per join or kept as files, whose caps are their phase's.
const PLACES = ['statusAnswer', 'registryEntry', 'joinAnswer', 'progressDelta', 'cosmeticGrant', 'hostGrant']
const IDENTITY = {
  algorithm: 'ed25519',
  accepted: ['ed25519'],
  longLived: 'ed25519+mldsa65',
  places: {
    statusAnswer:  'ed25519',          // Phase 299: the host signs status | nonce | its key fingerprint
    registryEntry: 'ed25519',          // Phase 299: the heartbeat's entry, with a sequence number
    joinAnswer:    'ed25519',          // Phase 228: the client signs join | host key fingerprint | nonce | DTLS certificate hash
    progressDelta: 'ed25519',          // Phase 230: the issuing host signs the delta
    cosmeticGrant: 'ed25519+mldsa65',  // Phase 231: the shop's issuer key is long-lived
    hostGrant:     'ed25519',          // Phase 231: a host issues grants for cosmetics earned in its world with its own key
  },
  privateKey: 'user://identity/',      // the client's; never sent anywhere
  hostKey: { listenHost: 'user://', dedicated: 'save' },
  joinMessage: ['join', 'hostFingerprint', 'nonce', 'dtlsCertHash'],
  statusMessage: ['status', 'nonce', 'hostFingerprint'],
  nonceBytes: 32,
  nonceTtlSeconds: 30,
  migration: 'bindOnFirstKey',
}
const STATUS_ANSWER = {
  size: 192,
  headerBytes: 21,       // magic 4 · format 1 · nonce 4 · protocol 2 · game port 2 · players 2 · max players 2 · instance 4
  versionBytes: 33,      // u8 length + VERSION_MAX_BYTES (32)
  nameBytes: 33,         // u8 length + 32 bytes of the world name
  tagBytes: 1,           // the signature's algorithm tag, as one byte (an index into the host's accepted list)
  nonceBytes: 16,        // the signed answer's nonce; the header's u32 is 4 of them, so 12 more ride
}
const HEADER_NONCE_BYTES = 4
const FINGERPRINT = { hash: 'sha256', encoding: 'hex', shortHexDigits: 16 }

const PORTABLE = 'portable'
const WORLD_BOUND = 'world_bound'
const CHARACTER_FIELDS = Object.keys(OWNERSHIP).filter((f) => OWNERSHIP[f] === 'character')
const TRAVELS = ['name', 'body', 'skills', 'skillXp']
const PORTABILITY = Object.fromEntries(CHARACTER_FIELDS.map((f) => [f, TRAVELS.includes(f) ? PORTABLE : WORLD_BOUND]))
const MUST_STAY = [
  'research', 'inventory', 'equipment', 'ownedStructures', 'booksLearned', 'clanMembership', 'position', 'spawnBed',
  'spawnPoint',
]

const IMPORT_POLICIES = ['local', 'trusted', 'open']
const IMPORT = {
  policies: IMPORT_POLICIES.slice(),
  defaultPolicy: 'local',
  bounds: {
    maxDeltas: 256,            // deltas one import may present
    maxFileBytes: 262144,      // bytes of one import's deltas, signatures included
    maxXpPerDelta: 1000,       // XP of one skill in one delta (a level-10 skill is 3,000 to 4,000 XP)
    maxXpPerKeyPerDay: 5000,   // XP imported for one player key per day, all skills
    importsPerKeyPerHour: 6,
  },
}
const DELTA_FIELDS = {
  playerKey:   'fingerprint',
  characterId: 'id',
  issuerKey:   'fingerprint',
  worldId:     'id',
  skillXp:     'skillXp',      // { <skill>: XP gained since the last delta }: a PORTABILITY field
  sequence:    'integer',
  signature:   'signature',
}

const COSMETIC_KINDS = ['skin', 'emote', 'decoration', 'pet']
const COSMETIC_ACTIONS = ['stack', 'trade', 'drop', 'chest', 'loot', 'gift']
const COSMETIC_RULES = Object.fromEntries(COSMETIC_ACTIONS.map((a) => [a, false]))
const COSMETICS = {}
const GRANT_FIELDS = ['cosmeticId', 'ownerKey', 'issuerKey', 'signature']

function portabilityData() {
  return {
    algorithms: JSON.parse(JSON.stringify(ALGORITHMS)),
    identity: JSON.parse(JSON.stringify(IDENTITY)),
    statusAnswer: { ...STATUS_ANSWER },
    fingerprint: { ...FINGERPRINT },
    characterFields: CHARACTER_FIELDS.slice(),
    portability: { ...PORTABILITY },
    import: JSON.parse(JSON.stringify(IMPORT)),
    deltaFields: { ...DELTA_FIELDS },
    cosmeticKinds: COSMETIC_KINDS.slice(),
    cosmeticRules: { ...COSMETIC_RULES },
    cosmetics: JSON.parse(JSON.stringify(COSMETICS)),
    grantFields: GRANT_FIELDS.slice(),
  }
}

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)
const isPosInt = (v) => Number.isInteger(v) && v > 0

// The bytes a signature may use in the signed status answer.
// A 32-bit nonce is too short to sign: an attacker could harvest answers and replay one from another address, so
// the signed answer's nonce is nonceBytes long, of which the header's u32 is the first 4.
function statusSignatureBudget(s) {
  return s.size - s.headerBytes - s.versionBytes - s.nameBytes - s.tagBytes - (s.nonceBytes - HEADER_NONCE_BYTES)
}

function algorithmProblems(algorithms) {
  const p = []
  if (!isObj(algorithms) || !Object.keys(algorithms).length) return ['algorithms must be a non-empty { tag: { ... } }']
  for (const [tag, a] of Object.entries(algorithms)) {
    if (!TAG_RE.test(tag)) { p.push(`algorithm tag "${tag}" must be lower-case letters and digits, parts joined by '+'`); continue }
    if (!isObj(a)) { p.push(`algorithms.${tag} must be an object`); continue }
    if (!isPosInt(a.publicKeyBytes)) p.push(`algorithms.${tag}.publicKeyBytes must be a positive integer`)
    if (!isPosInt(a.signatureBytes)) p.push(`algorithms.${tag}.signatureBytes must be a positive integer`)
    if (typeof a.postQuantum !== 'boolean') p.push(`algorithms.${tag}.postQuantum must be true or false`)
    if (!KEYGEN.includes(a.keygen)) p.push(`algorithms.${tag}.keygen must be one of ${KEYGEN.join(', ')}`)
    if (!DEPENDENCIES.includes(a.dependency)) p.push(`algorithms.${tag}.dependency must be one of ${DEPENDENCIES.join(', ')}`)
    if (!WITHOUT_NATIVE.includes(a.withoutNative)) p.push(`algorithms.${tag}.withoutNative must be one of ${WITHOUT_NATIVE.join(', ')}`)
    const hybrid = tag.includes('+')
    if (hybrid) {
      const parts = tag.split('+')
      if (JSON.stringify(a.parts) !== JSON.stringify(parts)) p.push(`algorithms.${tag}.parts must be ${JSON.stringify(parts)}`)
      for (const part of parts) {
        const pa = algorithms[part]
        if (!isObj(pa)) { p.push(`algorithms.${tag}: part ${part} is not a known algorithm`); continue }
        if (pa.parts) p.push(`algorithms.${tag}: part ${part} is itself a hybrid`)
      }
      if (parts.every((part) => isObj(algorithms[part]))) {
        const sum = (k) => parts.reduce((n, part) => n + algorithms[part][k], 0)
        // keygen of a hybrid is its slowest part's
        const kg = parts.some((part) => algorithms[part].keygen === 'slow') ? 'slow' : 'fast'
        if (a.keygen !== kg) p.push(`algorithms.${tag}.keygen must be ${kg}, its slowest part's`)
        if (a.signatureBytes !== sum('signatureBytes')) p.push(`algorithms.${tag}.signatureBytes must be its parts' sum, ${sum('signatureBytes')}: both signatures ride`)
        if (a.publicKeyBytes !== sum('publicKeyBytes')) p.push(`algorithms.${tag}.publicKeyBytes must be its parts' sum, ${sum('publicKeyBytes')}`)
        // A hybrid is safe while either part holds: post-quantum when any part is.
        if (a.postQuantum !== parts.some((part) => algorithms[part].postQuantum)) p.push(`algorithms.${tag}.postQuantum must be true exactly when a part is post-quantum`)
      }
    } else if (a.parts !== undefined) p.push(`algorithms.${tag} is not a hybrid and must not list parts`)
  }
  return p
}

function identityProblems(d) {
  const p = []
  const algorithms = isObj(d.algorithms) ? d.algorithms : {}
  const known = (tag) => typeof tag === 'string' && Object.hasOwn(algorithms, tag) && isObj(algorithms[tag])
  const id = d.identity
  if (!isObj(id)) return ['identity must be the PlayerKeyIdentity decision object']
  if (id.algorithm === undefined || id.algorithm === null || id.algorithm === '') {
    p.push('identity.algorithm: the decision chose no algorithm')
  } else if (!known(id.algorithm)) {
    p.push(`identity.algorithm "${id.algorithm}" is not a known algorithm tag (${Object.keys(algorithms).join(', ')})`)
  } else if (algorithms[id.algorithm].withoutNative === 'unavailable') {
    // native/README.md: the game runs without the extension, so every player needs a GDScript or built-in path.
    p.push(`identity.algorithm "${id.algorithm}" cannot run without the native library: every player key needs it`)
  }
  if (!Array.isArray(id.accepted) || !id.accepted.length) p.push('identity.accepted must list the tags a host accepts')
  else {
    for (const tag of id.accepted) if (!known(tag)) p.push(`identity.accepted: "${tag}" is not a known algorithm tag`)
    if (known(id.algorithm) && !id.accepted.includes(id.algorithm)) p.push(`identity.accepted must include the chosen algorithm "${id.algorithm}"`)
    if (new Set(id.accepted).size !== id.accepted.length) p.push('identity.accepted lists a tag twice')
  }
  if (!known(id.longLived)) p.push(`identity.longLived "${id.longLived}" is not a known algorithm tag`)
  else if (!algorithms[id.longLived].postQuantum) p.push(`identity.longLived "${id.longLived}" must be post-quantum: those keys sign what players keep`)
  if (!isObj(id.places)) p.push('identity.places must be { place: algorithm tag }')
  else {
    for (const place of PLACES) if (!Object.hasOwn(id.places, place)) p.push(`identity.places has no ${place}`)
    for (const [place, tag] of Object.entries(id.places)) {
      if (!PLACES.includes(place)) p.push(`identity.places.${place} is not a known place (${PLACES.join(', ')})`)
      if (!known(tag)) { p.push(`identity.places.${place}: "${tag}" is not a known algorithm tag`); continue }
    }
    if (known(id.places.statusAnswer) && isObj(d.statusAnswer) && Number.isFinite(statusSignatureBudget(d.statusAnswer))) {
      const budget = statusSignatureBudget(d.statusAnswer)
      const bytes = algorithms[id.places.statusAnswer].signatureBytes
      if (bytes > budget) p.push(`identity.places.statusAnswer: a ${id.places.statusAnswer} signature is ${bytes} bytes, over the status answer's ${budget}-byte budget (ServerStatus.ANSWER_SIZE ${d.statusAnswer.size})`)
    }
    if (known(id.places.cosmeticGrant) && known(id.longLived) && id.places.cosmeticGrant !== id.longLived) {
      p.push(`identity.places.cosmeticGrant must use the long-lived algorithm "${id.longLived}": a grant is kept`)
    }
    // A host signs its grants with its own key (Phases 228/299), which every host has without the native library.
    if (known(id.places.hostGrant) && known(id.algorithm) && id.places.hostGrant !== id.algorithm) {
      p.push(`identity.places.hostGrant must be the host key's algorithm "${id.algorithm}": a host has no second key`)
    }
  }
  const s = d.statusAnswer
  if (!isObj(s) || !['size', 'headerBytes', 'versionBytes', 'nameBytes', 'tagBytes', 'nonceBytes'].every((k) => isPosInt(s[k]))) {
    p.push('statusAnswer must give size, headerBytes, versionBytes, nameBytes, tagBytes and nonceBytes as positive integers')
  } else {
    if (s.nonceBytes < 16) p.push(`statusAnswer.nonceBytes must be at least 16, got ${s.nonceBytes}: a short signed nonce can be harvested and replayed`)
    if (statusSignatureBudget(s) < 0) p.push('statusAnswer: the fixed fields are larger than the answer')
  }
  if (JSON.stringify(id.joinMessage) !== JSON.stringify(['join', 'hostFingerprint', 'nonce', 'dtlsCertHash'])) {
    p.push('identity.joinMessage must be join | hostFingerprint | nonce | dtlsCertHash: binding the host key stops a relayed nonce, binding the pinned DTLS certificate stops a relayed handshake')
  }
  if (JSON.stringify(id.statusMessage) !== JSON.stringify(['status', 'nonce', 'hostFingerprint'])) {
    p.push('identity.statusMessage must be status | nonce | hostFingerprint: the address must answer for the entry\'s key')
  }
  if (!Number.isInteger(id.nonceBytes) || id.nonceBytes < 16) p.push('identity.nonceBytes must be an integer of at least 16')
  if (!isPosInt(id.nonceTtlSeconds) || id.nonceTtlSeconds > 300) p.push('identity.nonceTtlSeconds must be an integer from 1 to 300')
  if (typeof id.privateKey !== 'string' || !id.privateKey.startsWith('user://')) p.push('identity.privateKey must live under user://: it never leaves the player\'s machine')
  if (id.migration !== 'bindOnFirstKey') p.push(`identity.migration must be "bindOnFirstKey", got ${id.migration}`)
  const f = d.fingerprint
  if (!isObj(f) || f.hash !== 'sha256' || f.encoding !== 'hex' || !Number.isInteger(f.shortHexDigits) || f.shortHexDigits < 8 || f.shortHexDigits > 64) {
    p.push('fingerprint must be { hash: "sha256", encoding: "hex", shortHexDigits: 8..64 }')
  }
  return p
}

function portabilityTableProblems(d) {
  const p = []
  if (JSON.stringify(d.characterFields) !== JSON.stringify(CHARACTER_FIELDS)) p.push('characterFields must be every field CharacterRoster.ownership gives the character')
  if (!isObj(d.portability)) { p.push('portability must be { character field: "portable" | "world_bound" }'); d = { ...d, portability: {} } }
  for (const [f, v] of Object.entries(d.portability)) {
    if (v !== PORTABLE && v !== WORLD_BOUND) p.push(`portability.${f}: "${v}" is not portable or world_bound`)
    if (!CHARACTER_FIELDS.includes(f)) p.push(`portability.${f} is not a character field (CharacterRoster.ownership)`)
  }
  for (const f of CHARACTER_FIELDS) if (!Object.hasOwn(d.portability, f)) p.push(`portability has no ${f}: every character field is marked`)
  for (const f of MUST_STAY) {
    if (d.portability[f] === PORTABLE) p.push(`${f} is portable: it is won in one world and must stay world_bound`)
  }
  const im = d.import
  if (!isObj(im)) p.push('import must be the world import policy object')
  else {
    if (JSON.stringify(im.policies) !== JSON.stringify(IMPORT_POLICIES)) p.push(`import.policies must be ${IMPORT_POLICIES.join(', ')}`)
    if (im.defaultPolicy !== 'local') p.push(`import.defaultPolicy must be "local" (a character starts from scratch), got ${im.defaultPolicy}`)
    const b = im.bounds
    const keys = ['maxDeltas', 'maxFileBytes', 'maxXpPerDelta', 'maxXpPerKeyPerDay', 'importsPerKeyPerHour']
    if (!isObj(b)) p.push('import.bounds must cap every import')
    else {
      for (const k of keys) if (!isPosInt(b[k])) p.push(`import.bounds.${k} must be a positive integer`)
      if (isPosInt(b.maxXpPerDelta) && isPosInt(b.maxXpPerKeyPerDay) && b.maxXpPerKeyPerDay < b.maxXpPerDelta) p.push('import.bounds.maxXpPerKeyPerDay is under maxXpPerDelta')
    }
  }
  if (!isObj(d.deltaFields)) p.push('deltaFields must be { field: kind }')
  else {
    for (const k of Object.keys(DELTA_FIELDS)) if (!Object.hasOwn(d.deltaFields, k)) p.push(`deltaFields has no ${k}`)
    for (const k of Object.keys(d.deltaFields)) if (!Object.hasOwn(DELTA_FIELDS, k)) p.push(`deltaFields.${k} is not a progress delta field`)
    const progress = Object.values(d.deltaFields).filter((v) => CHARACTER_FIELDS.includes(v))
    for (const f of progress) if (d.portability[f] !== PORTABLE) p.push(`deltaFields carries ${f}, which is ${d.portability[f]}: a delta carries only portable progress`)
  }
  return p
}

function cosmeticProblems(d) {
  const p = []
  if (JSON.stringify(d.cosmeticKinds) !== JSON.stringify(COSMETIC_KINDS)) p.push(`cosmeticKinds must be ${COSMETIC_KINDS.join(', ')} (MonetizationRules)`)
  if (!isObj(d.cosmeticRules)) p.push('cosmeticRules must be { action: false }')
  else {
    for (const a of COSMETIC_ACTIONS) {
      if (d.cosmeticRules[a] !== false) p.push(`cosmeticRules.${a} must be false: a cosmetic is never an item`)
    }
  }
  if (!isObj(d.cosmetics)) p.push('cosmetics must be { id: { kind, nameKey } }')
  else {
    for (const [cid, c] of Object.entries(d.cosmetics)) {
      if (!/^[a-z][a-z0-9_]*$/.test(cid)) p.push(`cosmetic id "${cid}" must be lower_snake_case`)
      if (!isObj(c)) { p.push(`cosmetics.${cid} must be an object`); continue }
      if (!COSMETIC_KINDS.includes(c.kind)) p.push(`cosmetics.${cid}.kind "${c.kind}" is not one of ${COSMETIC_KINDS.join(', ')}`)
      if (c.nameKey !== `cosmetic.${cid}.name`) p.push(`cosmetics.${cid}.nameKey must be the locale key cosmetic.${cid}.name`)
      for (const a of COSMETIC_ACTIONS) {
        if (Object.hasOwn(c, a) && c[a] !== false) p.push(`cosmetics.${cid} can ${a === 'chest' ? 'be stored in a chest' : a}: a cosmetic is never an item`)
      }
      for (const k of Object.keys(c)) {
        if (!['kind', 'nameKey', ...COSMETIC_ACTIONS].includes(k)) p.push(`cosmetics.${cid}.${k} is not a cosmetic field`)
      }
    }
  }
  if (JSON.stringify(d.grantFields) !== JSON.stringify(GRANT_FIELDS)) p.push(`grantFields must be ${GRANT_FIELDS.join(', ')}`)
  return p
}

function portabilityProblems(d) {
  return [...algorithmProblems(d.algorithms), ...identityProblems(d), ...portabilityTableProblems(d), ...cosmeticProblems(d)]
}

function validatePortability(d) {
  const problems = portabilityProblems(d)
  if (problems.length) throw new Error('Identity and portability (Phase 227) are invalid:\n  ' + problems.join('\n  '))
}

const decisionStateMachine = (initial) => ({
  field: 'status',
  initial,
  states: {
    proposed:   'Decision is under community discussion',
    accepted:   'Decision is ratified and in effect',
    superseded: { description: 'Decision has been replaced by a newer decision', terminal: true },
  },
  transitions: [
    { from: 'proposed',              to: 'accepted',   trigger: 'accept' },
    { from: ['proposed', 'accepted'], to: 'superseded', trigger: 'supersede' },
  ],
})

const PlayerKeyIdentity = defineEntity({
  tags: ['decision'],
  description:
    'A player is a public key (Phase 227; supersedes PlayerIdentityModel). The client generates a signing keypair ' +
    'once and keeps the private key in ' + IDENTITY.privateKey + ', never sent anywhere. The id the host stores for ' +
    'the account is the key\'s fingerprint (\'<tag>:\' + hex SHA-256 of the public key). On join the host sends its ' +
    'own public key and a fresh single-use nonce (' + IDENTITY.nonceBytes + ' bytes, ' + IDENTITY.nonceTtlSeconds +
    ' s), and the client signs join | host key fingerprint | nonce | the hash of the DTLS certificate it pinned, so presenting someone ' +
    'else\'s id without their private key fails, a nonce relayed from another host does not verify here, and a ' +
    'handshake relayed through another DTLS session does not verify either. Every host has a key too ' +
    '(user:// for a listen host, the save folder for a dedicated server). Algorithm: ' + IDENTITY.algorithm +
    ' (32-byte keys, 64-byte signatures; native code with a GDScript reference for a build without the native ' +
    'library). Every key, fingerprint and signature carries its algorithm tag and a host keeps a list of the tags it ' +
    'accepts, so a post-quantum algorithm is added later as a new tag, not a migration. Keys that sign what players ' +
    'keep (the shop issuer, a release key) use ' + IDENTITY.longLived + ' from the start. Migration: a save keyed by ' +
    'a minted player_id is bound once to the first key that joins presenting the old cached id; the old id is ' +
    'refused after that.',
  goal: 'An identity no one can copy, so progress and cosmetics can be bound to a player and moved between worlds as evidence the host can verify',
  fields: {
    id:          { type: 'uuid', primaryKey: true },
    status:      { type: 'enum', values: ['proposed', 'accepted', 'superseded'], defaultValue: 'accepted' },
    decided:     { type: 'string', description: 'The day the decision was made (the arc on 2026-11-07, the algorithm in Phase 227)', defaultValue: '2026-12-12' },
    supersedes:  { type: 'string', description: 'The decision this one replaces', defaultValue: 'PlayerIdentityModel' },
    algorithms:  { type: 'json', description: '{ <tag>: { publicKeyBytes, signatureBytes, postQuantum, keygen, dependency, withoutNative, parts? } }: every algorithm considered', defaultValue: ALGORITHMS },
    algorithm:   { type: 'string', description: 'The tag every player key and host key uses', defaultValue: IDENTITY.algorithm },
    accepted:    { type: 'json', description: 'The algorithm tags a host accepts; any other is refused', defaultValue: IDENTITY.accepted },
    longLived:   { type: 'string', description: 'The tag of long-lived keys that sign what players install or keep', defaultValue: IDENTITY.longLived },
    places:      { type: 'json', description: '{ <where a signature rides>: <tag> }', defaultValue: IDENTITY.places },
    statusAnswer: { type: 'json', description: 'The signed status answer\'s layout: { size, headerBytes, versionBytes, nameBytes, tagBytes, nonceBytes }; the rest is the signature\'s budget', defaultValue: STATUS_ANSWER },
    fingerprint: { type: 'json', description: 'How a key\'s fingerprint is made: { hash, encoding, shortHexDigits }', defaultValue: FINGERPRINT },
    nonceBytes:  { type: 'integer', description: 'Bytes of the host\'s join nonce', defaultValue: IDENTITY.nonceBytes },
    nonceTtlSeconds: { type: 'integer', description: 'Seconds a join nonce stays valid; used once', defaultValue: IDENTITY.nonceTtlSeconds },
    migration:   { type: 'string', description: '"bindOnFirstKey": a minted player_id is bound to the first key that presents it, then refused', defaultValue: IDENTITY.migration },
  },
  stateMachine: decisionStateMachine('accepted'),
  behaviors: {
    accept: {
      description: 'Ratify this decision',
      rules: ['Decided by the project owner (the arc, 2026-11-07)'],
      auth: { roles: ['maintainer'] },
    },
    supersede: {
      description: 'Mark this decision as replaced by a newer one',
      rules: ['A replacement decision must be accepted first'],
      auth: { roles: ['maintainer'] },
    },
  },
})

const fieldsMarked = (mark) => CHARACTER_FIELDS.filter((f) => PORTABILITY[f] === mark)

const CharacterPortability = defineEntity({
  tags: ['world-system'],
  description:
    'What of a character travels between worlds (Phase 227; runtime Phase 230). Only knowledge moves, and only as ' +
    'evidence the host can verify. Portable: ' + fieldsMarked(PORTABLE).join(', ') + '. World-bound: ' +
    fieldsMarked(WORLD_BOUND).join(', ') + '. Skill XP travels only in progress deltas signed by the host that ' +
    'counted it, never as a total the client holds; name and appearance are presented by the client. A world\'s ' +
    'import policy decides which deltas it adds: local (the default; every character starts from scratch), ' +
    'trusted (deltas signed by listed host keys) or open (deltas signed by any host; never the default). An import ' +
    'is bounded: at most ' + IMPORT.bounds.maxDeltas + ' deltas and ' + IMPORT.bounds.maxFileBytes + ' bytes, ' +
    IMPORT.bounds.maxXpPerDelta + ' XP per skill per delta, ' + IMPORT.bounds.maxXpPerKeyPerDay + ' XP per key per ' +
    'day and ' + IMPORT.bounds.importsPerKeyPerHour + ' imports per key per hour. Skills stay capped by the gear ' +
    '(GearTiers, Phase 229), so an imported master still climbs the new world\'s gear ladder.',
  goal: 'A character can level up in a friend\'s world and keep that progress at home, without one world flooding another\'s economy',
  fields: {
    id:            { type: 'uuid', primaryKey: true },
    portability:   { type: 'json', description: '{ <character field>: "portable" | "world_bound" }, every field CharacterRoster gives the character', defaultValue: PORTABILITY },
    importPolicies: { type: 'json', description: 'The world import policies', defaultValue: IMPORT_POLICIES },
    defaultPolicy: { type: 'string', description: 'A world\'s import policy unless the host sets another', defaultValue: IMPORT.defaultPolicy },
    importBounds:  { type: 'json', description: '{ maxDeltas, maxFileBytes, maxXpPerDelta, maxXpPerKeyPerDay, importsPerKeyPerHour }', defaultValue: IMPORT.bounds },
  },
  behaviors: {
    importCharacter: {
      description: 'Join a world with a character from another world',
      rules: [
        'A local world ignores the import and offers a fresh character',
        'Skill XP comes only from verified deltas whose player key signed the join; never from a client-held total',
        'Keep only issuers the policy accepts; skip deltas this host signed and duplicates by (issuer, sequence)',
        'Record the applied (issuer, sequence) pairs per player key, so the same deltas add nothing next time',
        'The character arrives with no items, research, books, clan or structures',
      ],
      auth: { roles: ['maintainer'] },
    },
  },
})

const ProgressDelta = defineEntity({
  tags: ['player'],
  description:
    'The skill XP a character gained in one world since the last delta, signed by that world\'s host (Phase 227; ' +
    'issued and imported in Phase 230). Sent at every autosave and on a clean logout or shutdown; the client keeps ' +
    'the deltas in user://characters/<id>/.',
  goal: 'Evidence of progress a host can verify without trusting the client',
  fields: {
    id:          { type: 'uuid', primaryKey: true },
    playerKey:   { type: 'string', description: 'Fingerprint of the account key the delta was issued to' },
    characterId: { type: 'uuid', description: 'The character that gained the XP' },
    issuerKey:   { type: 'string', description: 'Fingerprint of the issuing host\'s key' },
    worldId:     { type: 'uuid', description: 'The issuing world' },
    skillXp:     { type: 'json', description: '{ <skill>: XP gained since the last delta }' },
    sequence:    { type: 'integer', description: 'The issuer\'s sequence number for this player key; (issuer, sequence) is applied once' },
    signature:   { type: 'string', description: 'The issuer\'s tagged signature over every other field' },
  },
})

const Cosmetic = defineEntity({
  tags: ['cosmetic'],
  description:
    'A cosmetic (Phase 227; runtime Phase 231): a ' + COSMETIC_KINDS.join(', ') + ', as MonetizationRules permits. ' +
    'It is never an item: it has no stack, and is never traded, dropped, stored in a chest, looted or gifted. It is ' +
    'owned through a CosmeticGrant bound to the owner\'s key, travels to every world and is worn only by the ' +
    'owner\'s own characters. Its name is a locale key (cosmetic.<id>.name).',
  goal: 'Let cosmetics fund the project without touching any world\'s economy',
  fields: {
    id:      { type: 'string', primaryKey: true },
    kind:    { type: 'enum', values: COSMETIC_KINDS },
    nameKey: { type: 'string', description: 'The locale key of its name: cosmetic.<id>.name' },
  },
})

const CosmeticGrant = defineEntity({
  tags: ['cosmetic'],
  description:
    'Ownership of a cosmetic (Phase 227; runtime Phase 231): signed by an issuer key with the long-lived ' +
    IDENTITY.longLived + ' algorithm. A host accepts it only when its owner key is the key that signed the join, so ' +
    'a copied grant file does nothing.',
  goal: 'Bind a cosmetic to one player key',
  fields: {
    id:         { type: 'uuid', primaryKey: true },
    cosmeticId: { type: 'string', description: 'The cosmetic granted' },
    ownerKey:   { type: 'string', description: 'Fingerprint of the owner\'s key' },
    issuerKey:  { type: 'string', description: 'Fingerprint of the issuer\'s key (the shop, or a host for cosmetics earned in its world)' },
    signature:  { type: 'string', description: 'The issuer\'s tagged signature over the other fields' },
  },
})

module.exports = {
  ALGORITHMS, IDENTITY, STATUS_ANSWER, FINGERPRINT, PLACES, CHARACTER_FIELDS, PORTABILITY, MUST_STAY, IMPORT,
  IMPORT_POLICIES, DELTA_FIELDS, COSMETIC_KINDS, COSMETIC_ACTIONS, COSMETIC_RULES, COSMETICS, GRANT_FIELDS,
  portabilityData, portabilityProblems, statusSignatureBudget, validatePortability,
  PlayerKeyIdentity, CharacterPortability, ProgressDelta, Cosmetic, CosmeticGrant,
}
