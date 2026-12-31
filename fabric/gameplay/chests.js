const { defineEntity } = require('@newel/core')

// Phase 203 — chests and doors. Each has an access mode its owner sets: `owner` (the owner alone; for a clan
// chest any member), `clan` (any member of the owner's clan) or `everyone`. A locked one can be broken open
// (StructureDurability) or picked (Lockpicking). Phase 208 reads this from GameData.WORLD_SYSTEMS["ChestsAndDoors"]
// and adds the placeable stations.
//
// `accessModes`, `defaultMode`, `setBy` (always `owner`).
// `clanPickup` the clan permission (Clan.roles) that takes a clan's chest or door down (Phase 391): it belongs to
//             the clan, so whoever placed it has no more right to it than their role gives, and none after leaving.
// `stations`  station type -> { placementItem, lockMaterial, capacityStacks?, spillsOnDestroy? }: one placement
//             consumes `placementItem` (an item tagged `station`); `lockMaterial` is the lock's material (a key
//             of `locks.materials`). A destroyed chest spills its contents for anyone.
// `locks`     a lock's difficulty = `materials[lock material]` × `technologies[the owner's best lock technology]`
//             (`none` when they know none of them). Its durability = the material's durability ×
//             `durabilityFactor` × the same technology multiplier. A pick takes `pickSeconds` × difficulty,
//             shortened by (1 − `skillSpeedup` × Lockpicking level / levelCap); a failed pick breaks the tool
//             with `breakChance` / difficulty… capped at 1, and the owner is told. A pick needs an item that can do
//             `work` (Phase 208, the Lockpick; Phase 296: Equipment.workTraits.pickLock).
//             `xpCap` (Phase 396) is the Lockpicking XP one lock teaches in all, whoever picks it, like the combat
//             block's maxHitsPerTarget: it never refills. A lock placed by the picker's own player key teaches nothing.
const CHESTS_AND_DOORS = {
  accessModes: ['owner', 'clan', 'everyone'],
  defaultMode: 'owner',
  setBy: 'owner',
  clanPickup: 'dismantleClanStructures',
  stations: {
    chest: { placementItem: 'Chest', lockMaterial: 'Ferrite', capacityStacks: 20, spillsOnDestroy: true },
    door:  { placementItem: 'Door', lockMaterial: 'Ferrite' },
  },
  locks: {
    materials: { Thornwood: 1, Duskfiber: 1.5, Ashite: 2, Ferrite: 3, Aethermite: 4, Veilsteel: 6, Voidite: 8 },
    technologies: { none: 1, TechBasicCarpentry: 1.25, TechBasicSmithing: 1.5, TechMasterForge: 2.5 },
    durabilityFactor: 2,
    pickSeconds: 6,
    skillSpeedup: 0.6,
    breakChance: 0.3,
    work: 'pickLock',
    xpCap: 45,
  },
}

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)
const isNum = (v) => typeof v === 'number' && Number.isFinite(v)

function chestsData() { return JSON.parse(JSON.stringify(CHESTS_AND_DOORS)) }

function chestsRefs() {
  const tagged = (table, tag) => Object.entries(table).filter(([, e]) => e && (e.tags || []).includes(tag)).map(([k]) => k)
  const items = require('./items')
  const { clan } = require('./clan').clanData()
  const { WORK } = require('./work')
  return {
    materials: tagged(require('../world/materials'), 'material'),
    technologies: tagged(require('./technology'), 'technology'),
    clanPermissions: Object.keys(clan.roles[clan.founderRole]),
    stationItems: tagged(items, 'station'),
    pickXp: WORK.lockpick.xp,
    itemWorks: [...new Set(Object.values(items).flatMap((e) => Object.keys((e && e.fields && e.fields.works && e.fields.works.defaultValue) || {})))],
  }
}

/** Problems with the chest and door table, as strings. */
function chestsProblems(d, refs) {
  const p = []
  if (JSON.stringify(d.accessModes) !== JSON.stringify(['owner', 'clan', 'everyone'])) p.push('ChestsAndDoors.accessModes must be ["owner", "clan", "everyone"]')
  if (!(d.accessModes || []).includes(d.defaultMode)) p.push(`ChestsAndDoors.defaultMode "${d.defaultMode}" is not an access mode`)
  if (d.setBy !== 'owner') p.push('ChestsAndDoors.setBy must be "owner": only the owner changes a mode')
  if (!(refs.clanPermissions || []).includes(d.clanPickup)) p.push(`ChestsAndDoors.clanPickup "${d.clanPickup}" is not a clan permission`)
  const st = isObj(d.stations) ? d.stations : {}
  for (const k of ['chest', 'door']) if (!isObj(st[k])) p.push(`ChestsAndDoors.stations.${k} is missing`)
  if (st.chest) {
    if (!Number.isInteger(st.chest.capacityStacks) || st.chest.capacityStacks < 1) p.push('ChestsAndDoors.stations.chest.capacityStacks must be an integer >= 1')
    if (st.chest.spillsOnDestroy !== true) p.push('ChestsAndDoors.stations.chest.spillsOnDestroy must be true: a destroyed chest spills its contents to anyone')
  }
  const l = isObj(d.locks) ? d.locks : {}
  const mats = isObj(l.materials) ? l.materials : {}
  const placed = new Set()
  for (const [k, s] of Object.entries(st)) {
    if (!isObj(s)) continue
    if (!(refs.stationItems || []).includes(s.placementItem)) p.push(`ChestsAndDoors.stations.${k}.placementItem "${s.placementItem}" is not an item tagged station`)
    else if (placed.has(s.placementItem)) p.push(`ChestsAndDoors.stations.${k}.placementItem "${s.placementItem}" places two station types`)
    placed.add(s.placementItem)
    if (!(s.lockMaterial in mats)) p.push(`ChestsAndDoors.stations.${k}.lockMaterial "${s.lockMaterial}" is not a lock material`)
  }
  if (Object.keys(mats).length === 0) p.push('ChestsAndDoors.locks.materials must name at least one material')
  for (const [k, v] of Object.entries(mats)) {
    if (!refs.materials.includes(k)) p.push(`ChestsAndDoors.locks.materials: "${k}" is not a material`)
    if (!isNum(v) || v < 1) p.push(`ChestsAndDoors.locks.materials.${k} must be >= 1`)
  }
  const techs = isObj(l.technologies) ? l.technologies : {}
  if (techs.none !== 1) p.push('ChestsAndDoors.locks.technologies.none must be 1')
  for (const [k, v] of Object.entries(techs)) {
    if (k !== 'none' && !refs.technologies.includes(k)) p.push(`ChestsAndDoors.locks.technologies: "${k}" is not a technology`)
    if (!isNum(v) || v < 1) p.push(`ChestsAndDoors.locks.technologies.${k} must be >= 1`)
  }
  for (const k of ['durabilityFactor', 'pickSeconds']) if (!isNum(l[k]) || l[k] <= 0) p.push(`ChestsAndDoors.locks.${k} must be > 0`)
  if (!isNum(l.skillSpeedup) || l.skillSpeedup < 0 || l.skillSpeedup >= 1) p.push('ChestsAndDoors.locks.skillSpeedup must be in [0, 1): no lock opens instantly')
  if (!isNum(l.breakChance) || l.breakChance < 0 || l.breakChance > 1) p.push('ChestsAndDoors.locks.breakChance must be in [0, 1]')
  if (!(refs.itemWorks || []).includes(l.work)) p.push(`ChestsAndDoors.locks.work "${l.work}" is no item's work: no lock could be picked`)
  if (!Number.isInteger(l.xpCap) || l.xpCap < refs.pickXp) p.push(`ChestsAndDoors.locks.xpCap must be an integer >= the XP of one pick (${refs.pickXp}): a lock teaches, but only so much`)
  return p
}

function validateChests(d, refs) {
  const problems = chestsProblems(d, refs)
  if (problems.length) throw new Error('Chest and door rules are invalid:\n  ' + problems.join('\n  '))
}

const ChestsAndDoors = defineEntity({
  tags: ['world-system'],
  description:
    'Chests and doors open for their owner only, their clan or everyone, as the owner sets. A locked one can be ' +
    'destroyed or picked; how hard depends on its material and the owner\'s lock technology. A destroyed chest ' +
    'spills its contents for anyone to take.',
  goal: 'Keep a house and its things safe without making them unbreakable (DurabilityAndDestruction, Phase 203)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: 'Chest and door table: { accessModes, defaultMode, setBy, clanPickup, stations, locks } (validated at fabric load)', defaultValue: CHESTS_AND_DOORS },
  },
  relations: {
    skill:    { name: 'skill',    kind: 'hasOne', target: 'Lockpicking' },
    decision: { name: 'decision', kind: 'hasOne', target: 'DurabilityAndDestruction' },
  },
  behaviors: {
    open: {
      description: 'Open, take from, put into or pass through',
      rules: ['The host checks the access mode on every open, take, put and pass', 'Only the owner changes the mode'],
      auth: { roles: ['maintainer'] },
    },
    pick: {
      description: 'Pick a lock with a tool',
      rules: ['Success opens it once', 'Failure can break the tool, and the owner is told',
        'One lock grants at most locks.xpCap Lockpicking XP in all, and none to a player whose key placed it'],
      auth: { roles: ['maintainer'] },
    },
  },
})

module.exports = { CHESTS_AND_DOORS, chestsData, chestsRefs, chestsProblems, validateChests, ChestsAndDoors }
