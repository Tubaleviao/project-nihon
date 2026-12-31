const { defineEntity } = require('@newel/core')

// Phase 343 — bows that shoot. The host simulates every arrow: a client only says where it aims.
//
//   ammo            the item one shot spends
//   bows            bow item -> drawSeconds (how long it is held before it can loose), speedMps, rangeM (the flight
//                   ends there; never past the host's interest radius), damageMultiplier (over the bow's own trait
//                   damage), gravityMps2 (the drop)
//   minIntervalSeconds, maxLivePerShooter, maxLive   the host's bounds
//   aim             spreadDeg (the cone an arrow leaves in), apprenticeBonus (the share Archery: Apprentice takes
//                   off it), windThresholdKmh and windFactor (above the threshold each km/h widens the cone by that
//                   many degrees: combat.js's "reduced by wind speed above 20 km/h"), critChance, and
//                   expertStationaryCrit (added for Archery: Expert against a target standing still)
//   xp              the Archery row: per hit, the killing blow once, the paying hits per creature (as Phase 340);
//                   the skill itself is `bow` in the WorkSkills combat block
//   windByWeather   the wind each weather state stands for

const RANGED = {
  ammo: 'Arrow',
  bows: {
    AethermiteBow: { drawSeconds: 0.8, speedMps: 45, rangeM: 72, damageMultiplier: 1.2, gravityMps2: 9.8 },
  },
  minIntervalSeconds: 0.6,
  maxLivePerShooter: 4,
  maxLive: 64,
  aim: { spreadDeg: 1.0, apprenticeBonus: 0.1, windThresholdKmh: 20, windFactor: 0.1, critChance: 0.05, expertStationaryCrit: 0.1 },
  xp: { hit: 3, kill: 12, maxHitsPerTarget: 6 },
  // There is no wind model: each weather state reads as this wind speed (km/h).
  windByWeather: { clear: 8, rain: 22, storm: 45, blizzard: 40, fog: 4, ash_fall: 18, electrical_storm: 35, void_storm: 30 },
}

// NetworkingSlice.AOI_RADIUS: an arrow past it would hit what its shooter's machine does not hold.
const INTEREST_RADIUS_M = 96

function rangedData() { return JSON.parse(JSON.stringify(RANGED)) }

function rangedRefs() {
  const items = require('./items')
  const category = (e) => e && e.fields.equipmentCategory && e.fields.equipmentCategory.defaultValue
  return {
    interestRadius: INTEREST_RADIUS_M,
    items: Object.keys(items),
    bows: Object.keys(items).filter((k) => category(items[k]) === 'bow'),
    weather: Object.keys(require('../world/weather').RULES.states),
  }
}

/** Problems with the ranged table, as strings. */
function rangedProblems(d, refs) {
  const p = []
  const above = (at, v) => { if (typeof v !== 'number' || !Number.isFinite(v) || v <= 0) p.push(`${at} must be above zero`) }
  const count = (at, v) => { if (!Number.isInteger(v) || v <= 0) p.push(`${at} must be a whole number above zero`) }
  if (!refs.items.includes(d.ammo)) p.push(`Ranged.ammo "${d.ammo}" is not an item`)
  const bows = d.bows || {}
  for (const b of refs.bows) if (!bows[b]) p.push(`Ranged.bows.${b}: a bow with no ranged row`)
  for (const [id, b] of Object.entries(bows)) {
    const at = `Ranged.bows.${id}`
    if (!refs.bows.includes(id)) p.push(`${at} is not a bow item`)
    for (const k of ['drawSeconds', 'speedMps', 'rangeM', 'damageMultiplier']) above(`${at}.${k}`, b[k])
    if (typeof b.gravityMps2 !== 'number' || !(b.gravityMps2 >= 0)) p.push(`${at}.gravityMps2 must not be negative`)
    if (b.rangeM > refs.interestRadius) p.push(`${at}.rangeM is past the host's interest radius of ${refs.interestRadius} m`)
  }
  above('Ranged.minIntervalSeconds', d.minIntervalSeconds)
  count('Ranged.maxLivePerShooter', d.maxLivePerShooter)
  count('Ranged.maxLive', d.maxLive)
  for (const k of ['spreadDeg', 'apprenticeBonus', 'windThresholdKmh', 'windFactor', 'critChance', 'expertStationaryCrit']) {
    if (typeof (d.aim || {})[k] !== 'number' || !(d.aim[k] >= 0)) p.push(`Ranged.aim.${k} must not be negative`)
  }
  for (const w of refs.weather) if (!(typeof (d.windByWeather || {})[w] === 'number' && d.windByWeather[w] >= 0)) p.push(`Ranged.windByWeather.${w} must give the wind of that weather`)
  if (!d.xp) p.push('Ranged.xp is missing: arrows that hit must grow Archery')
  else {
    for (const k of ['hit', 'kill', 'maxHitsPerTarget']) count(`Ranged.xp.${k}`, d.xp[k])
  }
  return p
}

function validateRanged(d, refs) {
  const problems = rangedProblems(d, refs)
  if (problems.length) throw new Error('Ranged rules are invalid:\n  ' + problems.join('\n  '))
}

const Ranged = defineEntity({
  tags: ['world-system'],
  description: 'Bows: the host simulates each arrow from the shooter, along gravity, to the first body or ground it meets.',
  goal: 'Ranged combat that teaches Archery (Phase 343)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: '{ ammo, bows, minIntervalSeconds, maxLivePerShooter, maxLive, aim, xp, windByWeather }', defaultValue: rangedData() },
  },
})

module.exports = { RANGED, INTEREST_RADIUS_M, rangedData, rangedRefs, rangedProblems, validateRanged, Ranged }
