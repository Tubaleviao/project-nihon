const { defineEntity } = require('@newel/core')

// Phase 348 — creatures keep hours. A creature names an `activity`; each activity has a curve over the sun's elevation
// (degrees, piecewise linear, flat past its ends) that multiplies the chance a chunk rolls a pack. At 0 the hours are
// over: nothing new spawns and the host sends the live ones to cover. Nocturnal hunters also notice players from
// farther away at night.

const ACTIVITIES = ['always', 'diurnal', 'nocturnal', 'crepuscular']

const ACTIVITY = {
  curves: {
    always:      [[-90, 1], [90, 1]],
    diurnal:     [[-8, 0], [0, 1]],
    nocturnal:   [[-6, 1], [4, 0]],
    crepuscular: [[-30, 0.25], [-8, 1], [8, 1], [25, 0.5]],
  },
  nightElevation: -6,    // the sun this low or lower is night
  nightAggroFactor: 1.4, // a nocturnal hunter's alert radius at night
}

function activityData() {
  return JSON.parse(JSON.stringify(ACTIVITY))
}

/** Every creature's activity, `always` where its file says nothing. */
function activityRefs() {
  const creatures = require('./creatures')
  const rows = {}
  for (const [k, e] of Object.entries(creatures)) {
    const f = (e && e.fields) || {}
    rows[k] = f.activity ? f.activity.defaultValue : 'always'
  }
  return { creatures: rows }
}

/** Problems with the table and the creatures' activities, as strings. */
function activityProblems(d, refs) {
  const p = []
  for (const [k, a] of Object.entries(refs.creatures || {})) {
    if (!ACTIVITIES.includes(a)) p.push(`${k}: unknown activity '${a}'`)
  }
  for (const a of ACTIVITIES) {
    const curve = (d.curves || {})[a]
    if (!Array.isArray(curve) || curve.length < 1) { p.push(`curves.${a} is missing`); continue }
    if (!curve.every((pt) => Array.isArray(pt) && pt.length === 2 && pt.every(Number.isFinite))) { p.push(`curves.${a} must be [elevation, multiplier] pairs`); continue }
    if (curve.some((pt, i) => i > 0 && pt[0] <= curve[i - 1][0])) p.push(`curves.${a}: elevations must rise`)
    if (curve.some((pt) => pt[1] < 0)) p.push(`curves.${a}: a multiplier is negative`)
    if (curve.every((pt) => pt[1] === 0)) p.push(`curves.${a} is zero at every elevation`)
  }
  for (const a of Object.keys(d.curves || {})) if (!ACTIVITIES.includes(a)) p.push(`curves: unknown activity '${a}'`)
  if (((d.curves || {}).always || []).some((pt) => pt[1] !== 1)) p.push('curves.always must be 1 everywhere')
  if (!Number.isFinite(d.nightElevation)) p.push('nightElevation must be a number')
  if (!(d.nightAggroFactor >= 1 && d.nightAggroFactor <= 3)) p.push('nightAggroFactor must be 1 to 3')
  return p
}

function validateCreatureActivity(d, refs) {
  const problems = activityProblems(d, refs)
  if (problems.length) throw new Error('Creature activity is invalid:\n  ' + problems.join('\n  '))
}

const CreatureActivity = defineEntity({
  tags: ['world-system'],
  description:
    'Creatures keep hours: each activity (diurnal, nocturnal, crepuscular, always) has a curve over the sun\'s ' +
    'elevation that scales spawning, and nocturnal hunters see farther at night.',
  goal: 'Night is different from day, not only darker (Phase 348)',
  fields: {
    id:               { type: 'uuid', primaryKey: true },
    curves:           { type: 'json', description: '{ <activity>: [[sun elevation in degrees, spawn multiplier], ...] }', defaultValue: ACTIVITY.curves },
    nightElevation:   { type: 'decimal', description: 'Sun elevation at or below which it is night', defaultValue: ACTIVITY.nightElevation },
    nightAggroFactor: { type: 'decimal', description: 'Alert-radius factor of a nocturnal hunter at night', defaultValue: ACTIVITY.nightAggroFactor },
  },
})

module.exports = { ACTIVITIES, CreatureActivity, activityData, activityRefs, activityProblems, validateCreatureActivity }
