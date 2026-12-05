const { defineEntity } = require('@newel/core')
const { SKILL_TIERS } = require('./skills/shared')

// Phase 271 — the skill wheel; Phase 313: one node per skill, drawn as its icon. A node has an `affinity` per
// profession (weights summing to 1; a skill no profession names has none and sits in the centre), a `depth` from
// 0 (anyone's) to 1 (unique to a profession, advanced), the skills it `requires` (named in its behaviors' rules,
// the lines on the wheel) and `tiers`: what each tier grants, an `ability` when a skill behavior requires that
// tier, else a `passive` bonus (so no tier is empty); the skill's page lists them. Affinity is derived from the
// professions' `relations` (a skill named by n professions gives each 1/n) unless AFFINITY_OVERRIDES names it.
// The Godot layout (src/ui/skill_wheel_layout.gd) places nodes from this table.

/** skill -> { profession: weight } — replaces the derived affinity (a shared skill sits between its professions). */
const AFFINITY_OVERRIDES = {
  Smithing: { Blacksmith: 0.7, Warrior: 0.3 },
}

function skillEntities() {
  const out = {}
  for (const [k, e] of Object.entries(require('./skills'))) if (e && e.tags && e.tags.includes('skill')) out[k] = e
  return out
}

function professionRelations() {
  const out = {}
  for (const [k, e] of Object.entries(require('./professions'))) {
    if (e && e.tags && e.tags.includes('profession')) out[k] = Object.values(e.relations || {}).map((r) => r.target)
  }
  return out
}

/** The tier a behavior requires: "Requires Smithing: Novice" -> 'novice'; null when none. */
function ruleTier(rule) {
  const m = /^Requires [^:]+: (\w+)/.exec(rule)
  const t = m && m[1].toLowerCase()
  return SKILL_TIERS.includes(t) ? t : null
}

/** skill -> skills it builds on (the lines of the wheel); a behavior rule "Requires X: tier" adds to it. */
const SKILL_REQUIRES = {
  ArcaneForging: ['Smithing', 'Alchemy'],
  Enchanting: ['ArcaneForging', 'ElementalMagic'],
  VoidSmithing: ['Smithing', 'VoidMagic'],
  Navigation: ['Cartography'],
  Tracking: ['Foraging'],
  Trade: ['Speechcraft'],
  Diplomacy: ['Speechcraft'],
}

/** Skills (other than itself) a skill builds on: SKILL_REQUIRES plus those its behaviors name in a "Requires X: tier" rule, sorted. */
function skillRequires(skill, e, skills) {
  const out = new Set(SKILL_REQUIRES[skill] || [])
  for (const def of Object.values(e.behaviors || {})) {
    for (const r of def.rules || []) {
      const m = /^Requires ([^:]+):/.exec(r)
      if (m && m[1] !== skill && skills[m[1]]) out.add(m[1])
    }
  }
  return [...out].sort()
}

/** Depth 0 (anyone's, the centre) to 1 (unique and advanced): no profession 0, shared 0.35, one profession 0.6,
 *  and always at least 0.1 past every skill it requires. */
function skillDepth(skill, nodes, memo, stack = []) {
  if (skill in memo) return memo[skill]
  if (stack.includes(skill)) return 0
  const n = nodes[skill]
  const profs = Object.keys(n.affinity).length
  let d = profs === 0 ? 0 : profs === 1 ? 0.6 : 0.35
  if (profs > 0) for (const r of n.requires) d = Math.max(d, skillDepth(r, nodes, memo, stack.concat(skill)) + 0.1)
  memo[skill] = Math.round(Math.min(1, d) * 100) / 100
  return memo[skill]
}

function skillWheelData() {
  const skills = skillEntities()
  const profs = professionRelations()
  const nodes = {}
  for (const [skill, e] of Object.entries(skills)) {
    let affinity = AFFINITY_OVERRIDES[skill]
    if (!affinity) {
      const names = Object.keys(profs).filter((p) => profs[p].includes(skill))
      affinity = {}
      for (const p of names) affinity[p] = 1 / names.length
    }
    const abilities = {}
    for (const [b, def] of Object.entries(e.behaviors || {})) {
      for (const r of def.rules || []) { const t = ruleTier(r); if (t && !abilities[t]) abilities[t] = b }
    }
    const tiers = {}
    for (const tier of SKILL_TIERS) {
      tiers[tier] = abilities[tier] ? { kind: 'ability', key: abilities[tier] } : { kind: 'passive', key: `${skill}.${tier}` }
    }
    nodes[skill] = { skill, icon: `icons/skills/${skill}.png.raw`, depth: 0, affinity, requires: skillRequires(skill, e, skills), tiers }
  }
  const memo = {}
  for (const skill of Object.keys(nodes)) nodes[skill].depth = skillDepth(skill, nodes, memo)
  return JSON.parse(JSON.stringify({ professions: Object.keys(profs), professionSkills: profs, nodes }))
}

function skillWheelRefs() {
  return { professions: Object.keys(professionRelations()), skills: Object.keys(skillEntities()), tiers: SKILL_TIERS }
}

/** Problems with the wheel table, as strings. */
function skillWheelProblems(d, refs) {
  const p = []
  const iconOwner = {}
  const skillNode = {}
  for (const [prof, list] of Object.entries(d.professionSkills || {})) for (const sk of list) if (!refs.skills.includes(sk)) p.push(`${prof}: unknown skill ${sk}`)
  for (const [id, n] of Object.entries(d.nodes || {})) {
    if (!refs.skills.includes(n.skill)) p.push(`${id}: unknown skill ${n.skill}`)
    if (n.skill !== id) p.push(`${id}: node id must be its skill ${n.skill}`)
    if (n.skill in skillNode) p.push(`${n.skill}: two nodes for one skill (${skillNode[n.skill]}, ${id})`)
    skillNode[n.skill] = id
    if (!n.icon) p.push(`${id}: no icon key`)
    else if (n.icon in iconOwner) p.push(`${id}: icon ${n.icon} is shared with ${iconOwner[n.icon]}`)
    else iconOwner[n.icon] = id
    let sum = 0
    for (const [prof, w] of Object.entries(n.affinity || {})) {
      if (!refs.professions.includes(prof)) p.push(`${id}: affinity to unknown profession ${prof}`)
      if (!(w > 0 && w <= 1)) p.push(`${id}: affinity ${prof} must be in (0, 1]`)
      sum += w
    }
    if (Math.abs(sum) > 1e-9 && Math.abs(sum - 1) > 1e-9) p.push(`${id}: affinities sum to ${sum}, not 0 or 1`)
    if (!(n.depth >= 0 && n.depth <= 1)) p.push(`${id}: depth ${n.depth} outside [0, 1]`)
    for (const r of n.requires || []) {
      if (!(r in d.nodes)) p.push(`${id}: requires unknown node ${r}`)
      else if (Object.keys(n.affinity || {}).length && !(n.depth > d.nodes[r].depth)) p.push(`${id}: depth does not grow past required skill ${r}`)
    }
    for (const t of refs.tiers) {
      const u = (n.tiers || {})[t]
      if (!u || !['recipe', 'ability', 'passive'].includes(u.kind) || !u.key) p.push(`${id}: tier ${t} unlocks nothing`)
    }
  }
  for (const s of refs.skills) if (!skillNode[s]) p.push(`${s}: skill has no wheel node`)
  return p
}

function validateSkillWheel(d, refs) {
  const problems = skillWheelProblems(d, refs)
  if (problems.length) throw new Error('Skill wheel is invalid:\n  ' + problems.join('\n  '))
}

const SkillWheel = defineEntity({
  tags: ['world-system'],
  description:
    'The skill wheel: each skill is one node with an icon, an affinity per profession (which pulls it toward that ' +
    'profession on the rim), a depth (how far from the centre it sits), the skills it requires and what each tier unlocks.',
  goal: 'Draw skills as a wheel of professions with shared skills in the centre instead of a grid of tiers (Phase 271), one icon per skill (Phase 313)',
  fields: {
    id:          { type: 'uuid', primaryKey: true },
    professions: { type: 'json', description: 'Profession ids, in rim order', defaultValue: skillWheelData().professions },
    professionSkills: { type: 'json', description: '{ <profession>: [skills it is built from] }', defaultValue: skillWheelData().professionSkills },
    nodes:       { type: 'json', description: '{ "<Skill>": { skill, icon, depth, affinity, requires, tiers: { <tier>: unlock } } }', defaultValue: skillWheelData().nodes },
  },
})

module.exports = { AFFINITY_OVERRIDES, SKILL_REQUIRES, skillWheelData, skillWheelRefs, skillWheelProblems, validateSkillWheel, SkillWheel }
