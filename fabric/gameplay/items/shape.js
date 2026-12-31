// Phase 151 — item shapes. An item's shape is an archetype (a closed list) plus the fabric material
// each named part of that archetype is made of. Generators (Phases 152-153) build models and icons
// from it; the material palette (Phase 22) colours each part.

// archetype -> the named parts it has. A shape's `parts` keys must be a subset of these and must
// cover all of them.
const ARCHETYPES = {
  pick:       ['head', 'handle'],
  axe:        ['head', 'handle'],
  sword:      ['blade', 'grip'],
  longsword:  ['blade', 'grip'],
  knife:      ['blade', 'grip'],
  saw:        ['blade', 'grip'],
  bow:        ['limb', 'grip', 'tip'],
  shield:     ['face', 'rim'],
  helmet:     ['shell', 'trim'],
  chestplate: ['plate', 'under'],
  cloak:      ['body', 'trim'],
  ingot:      ['body'],
  shard:      ['body'],
  dust:       ['body'],
  plank:      ['body'],
  block:      ['body'],
  orb:        ['core', 'frame'],
  tablet:     ['slab', 'rune'],
  potion:     ['glass', 'liquid'],
  rations:    ['body', 'wrap'],
  hearth:     ['base', 'fuel'],
  waystone:   ['stone', 'glyph'],
  bed:        ['frame', 'mattress'],
  chest:      ['box', 'band'],
  door:       ['panel', 'hinge'],
  lockpick:   ['pin', 'grip'],
  shovel:     ['head', 'handle'],
  hammer:     ['head', 'handle'],
  stick:      ['body'],
  rod:        ['limb', 'line'],   // Phase 322
  fish:       ['body'],
  hoe:        ['head', 'handle'],   // Phase 338
  seeds:      ['body'],
  produce:    ['body', 'leaf'],
  pebble:     ['body'],
  raft:       ['deck', 'lashing'],    // Phase 234
  boat:       ['hull', 'nails'],
  nails:      ['body'],
  // Phase 366 — placed stations, each with its own look.
  workbench:  ['top', 'feet'],
  forge:      ['hearth', 'hood', 'anvil', 'bellows', 'coal'],
  desk:       ['desk', 'shelf'],
  masonry:    ['slab', 'frame'],
  alchemy:    ['table', 'bowls'],
  workshop:   ['cabinet', 'lining'],
}

// Phase 381 — how each archetype that is used in the hand is held, in the hand's own frame while the arm hangs:
//   at    the grip point on the model, metres (the model's `grip` node; it goes to the palm)
//   tilt  degrees from the forearm's line towards the front, of the model's +Y (the shaft, head end up)
//   face  where the model's +Z (edge, or a shield's face) looks: `swing` the way a swing comes down, `back` the
//         other way, `out` away from the body
//   out   metres the item is moved away from the body
// A sword leans on from the forearm; a hafted tool is held near its end, square to the arm, head to the front, a shovel
// by the cross handle; a pick by the shaft; a knife leans down; a shield lies along the forearm, hand near its lower rim.
// The rod is the one item whose length is its +Z: its tilt turns +Y, so -20 dips the tip 20 degrees under level while the
// arm hangs straight, and 1 to 19 with the bent elbow of the standing pose. The suite holds every part of these models
// out of the body in each clip they are used in (`_test_heads_clear_the_body`), so re-run it after a change here.
const GRIPS = {
  pick:      { at: [0, 0.10, 0], tilt: 70, face: 'swing', out: 0.03 },
  axe:       { at: [0, 0, 0], tilt: 70, face: 'swing', out: 0.03 },
  hammer:    { at: [0, 0, 0], tilt: 70, face: 'swing', out: 0.03 },
  shovel:    { at: [0, 0.02, 0], tilt: 75, face: 'swing', out: 0.07 },
  sword:     { at: [0, 0, 0], tilt: 48, face: 'swing', out: 0.03 },
  longsword: { at: [0, 0, 0], tilt: 60, face: 'swing', out: 0.03 },
  knife:     { at: [0, 0, 0], tilt: 40, face: 'swing', out: 0.03 },
  saw:       { at: [0, 0, 0], tilt: 60, face: 'swing', out: 0.03 },
  bow:       { at: [0, 0, 0], tilt: 90, face: 'back', out: 0.03 },
  lockpick:  { at: [0, 0, 0], tilt: 60, face: 'swing', out: 0.02 },
  shield:    { at: [0, -0.22, -0.03], tilt: 180, face: 'out', out: 0.12 },
  hoe:       { at: [0, 0.22, 0], tilt: 65, face: 'swing', out: 0.04 },
  rod:       { at: [0, 0.02, -0.44], tilt: -20, face: 'back', out: 0.03 },
}
const FACES = ['swing', 'back', 'out']
// The equipment categories worn on the body; every other category is used in the hand.
const WORN = ['helmet', 'armor', 'clothing', 'cloak']

// Whether an item is used in the hand: it does work, deals damage, or its equipment category is a hand one.
function isHeld(ent) {
  const v = (k) => ent.fields[k] && ent.fields[k].defaultValue
  const any = (o) => o && Object.keys(o).length > 0
  const category = v('equipmentCategory')
  return !!(any(v('works')) || any(v('combatDamage')) || (category && !WORN.includes(category)))
}

function gripProblems(archetype, grip) {
  if (!grip) return [`archetype "${archetype}" is used in the hand but has no grip`]
  const num = (x) => typeof x === 'number' && Number.isFinite(x)
  const problems = []
  if (!(Array.isArray(grip.at) && grip.at.length === 3 && grip.at.every((x) => num(x) && Math.abs(x) <= 1))) problems.push(`archetype "${archetype}" grip.at must be three numbers within 1 m`)
  if (!(num(grip.tilt) && Math.abs(grip.tilt) <= 180)) problems.push(`archetype "${archetype}" grip.tilt must be -180..180`)
  if (!FACES.includes(grip.face)) problems.push(`archetype "${archetype}" grip.face must be one of ${FACES.join(', ')}`)
  if (!(num(grip.out) && grip.out >= 0 && grip.out <= 0.2)) problems.push(`archetype "${archetype}" grip.out must be 0..0.2`)
  return problems
}

// Materials an item's `hasOne` relations name but its shape deliberately does not draw (e.g. an
// axe's fibre lashing), keyed by the shape field. Kept off `defaultValue` so generated resources
// do not change; only the validator reads it.
const UNSHOWN = new WeakMap()

// Shape field for an item entity: `shape: itemShape({ archetype, parts, scale, unshown })`.
function itemShape({ archetype, parts, scale = 1, unshown = [] }) {
  const field = {
    type: 'json',
    description: 'Item shape: archetype, material per named part, uniform scale (Phase 151) and the grip of an item used in the hand (Phase 381)',
    defaultValue: { archetype, parts, scale, ...(GRIPS[archetype] ? { grip: GRIPS[archetype] } : {}) },
  }
  UNSHOWN.set(field, unshown)
  return field
}

// Returns a list of problems for every entity tagged `item`. `materialNames` is the set of
// fabric material keys.
function shapeProblems(entities, materialNames) {
  const problems = []
  const mats = new Set(materialNames)
  for (const [name, ent] of Object.entries(entities)) {
    if (!(ent.tags || []).includes('item')) continue
    const field = ent.fields && ent.fields.shape
    const shape = field && field.defaultValue
    if (!shape) { problems.push(`${name}: item has no shape`); continue }
    const parts = ARCHETYPES[shape.archetype]
    if (!parts) { problems.push(`${name}: unknown archetype "${shape.archetype}"`); continue }
    if (!(typeof shape.scale === 'number' && shape.scale > 0)) problems.push(`${name}: scale must be a positive number`)
    if (shape.grip || isHeld(ent)) problems.push(...gripProblems(shape.archetype, shape.grip).map((p) => `${name}: ${p}`))
    const given = shape.parts || {}
    for (const part of Object.keys(given)) {
      if (!parts.includes(part)) problems.push(`${name}: part "${part}" is not in archetype "${shape.archetype}"`)
    }
    for (const part of parts) {
      const mat = given[part]
      if (mat === undefined) problems.push(`${name}: archetype "${shape.archetype}" part "${part}" has no material`)
      else if (!mats.has(mat)) problems.push(`${name}: parts.${part} names missing material "${mat}"`)
    }
    // A material the item is made of (a `hasOne` relation to a material) must be drawn by some
    // part or listed in `unshown`, so a changed relation cannot drift from the shape.
    const drawn = new Set(Object.values(given))
    const unshown = UNSHOWN.get(field) || []
    for (const rel of Object.values(ent.relations || {})) {
      if (rel.kind !== 'hasOne' || !mats.has(rel.target)) continue
      if (!drawn.has(rel.target) && !unshown.includes(rel.target)) {
        problems.push(`${name}: made of "${rel.target}" (hasOne ${rel.name}) but no part uses it; add it to a part or to unshown`)
      }
    }
    const related = new Set(Object.values(ent.relations || {}).filter(r => r.kind === 'hasOne').map(r => r.target))
    for (const mat of unshown) {
      if (drawn.has(mat)) problems.push(`${name}: unshown "${mat}" is drawn by a part`)
      if (!related.has(mat)) problems.push(`${name}: unshown "${mat}" is not a material this item is made of`)
    }
  }
  return problems
}

function validateShapes(entities, materialNames) {
  const problems = shapeProblems(entities, materialNames)
  if (problems.length) throw new Error('Item shape validation failed:\n  ' + problems.join('\n  '))
}

module.exports = { ARCHETYPES, GRIPS, isHeld, itemShape, shapeProblems, validateShapes }
