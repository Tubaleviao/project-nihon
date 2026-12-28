const { defineEntity } = require('@newel/core')

// Phase 344 — moderation: what an admin may do about a disruptive player. The commands (each with the locale key of
// its usage line), how long a ban or mute lasts (`30m`, `12h`, `7d`, `perm`), the bounds of the lists and the audit
// log the host keeps, and the locale keys of every refusal and notice. A ban binds the player key's fingerprint
// (Phase 228), or the account id of a player from before keys. The host decides everything; a client only shows text.

// The duration grammar: a whole number and one of these units, or the word PERMANENT.
const GRAMMAR = { m: 60, h: 3600, d: 86400 }
const PERMANENT = 'perm'
const COMMANDS = ['kick', 'ban', 'unban', 'mute', 'unmute', 'bans', 'mutes']
const BOUNDS = ['maxSeconds', 'maxBans', 'maxMutes', 'maxLogLines', 'maxReasonLength', 'maxListed']

function moderationData() {
  return {
    commands: Object.fromEntries(COMMANDS.map((c) => [c, { usage: `chat.usage.${c}` }])),
    units: { ...GRAMMAR },
    permanent: PERMANENT,
    bounds: {
      maxSeconds: 365 * 86400, // a longer ban is `perm`
      maxBans: 1000,
      maxMutes: 500,
      maxLogLines: 1000, // the oldest lines go first
      maxReasonLength: 60, // a host message argument holds 64 characters
      maxListed: 6, // entries on one page of `/bans` or `/mutes`: the chat box shows 8 lines
    },
    messages: {
      banned: 'moderation.refused.banned',
      self: 'moderation.refused.self',
      admin: 'moderation.refused.admin',
      full: 'moderation.refused.full',
      badDuration: 'moderation.refused.duration',
      longDuration: 'moderation.refused.duration_max',
      notBanned: 'moderation.refused.not_banned',
      notMuted: 'moderation.refused.not_muted',
      ambiguous: 'moderation.refused.ambiguous',
      ambiguousPlayer: 'moderation.refused.ambiguous_player',
      notSaved: 'moderation.refused.not_saved',
      offline: 'moderation.refused.offline',
      kicked: 'moderation.notice.kicked',
      kickedReason: 'moderation.notice.kicked_reason',
      muted: 'moderation.notice.muted',
      unmuted: 'moderation.notice.unmuted',
      didKick: 'moderation.done.kick',
      didBan: 'moderation.done.ban',
      didUnban: 'moderation.done.unban',
      didMute: 'moderation.done.mute',
      didUnmute: 'moderation.done.unmute',
      listEmpty: 'moderation.list.empty',
      mutesEmpty: 'moderation.list.mutes_empty',
      listLine: 'moderation.list.line',
      listMore: 'moderation.list.more',
    },
  }
}

const KEY = /^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$/

/** Problems with the table; `catalogs` (optional) is { <locale>: Set(keys that have a text) }. */
function moderationProblems(d, catalogs) {
  const p = []
  for (const c of COMMANDS) if (!(d.commands || {})[c]) p.push(`command ${c} is missing`)
  const keys = []
  for (const [c, def] of Object.entries(d.commands || {})) {
    if (!COMMANDS.includes(c)) p.push(`unknown command ${c}`)
    if (!def || typeof def.usage !== 'string' || !KEY.test(def.usage)) p.push(`command ${c} has no usage key`)
    else keys.push(def.usage)
  }
  for (const [u, s] of Object.entries(d.units || {})) {
    if (!(u in GRAMMAR)) p.push(`duration unit ${u} is not in the grammar (${Object.keys(GRAMMAR).join(', ')})`)
    else if (s !== GRAMMAR[u]) p.push(`duration unit ${u} must be ${GRAMMAR[u]} seconds`)
  }
  for (const u of Object.keys(GRAMMAR)) if (!(u in (d.units || {}))) p.push(`duration unit ${u} is missing`)
  if (d.permanent !== PERMANENT) p.push(`permanent must be ${PERMANENT}`)
  for (const b of BOUNDS) {
    const v = (d.bounds || {})[b]
    if (!Number.isInteger(v) || v <= 0) p.push(`bound ${b} must be a whole number above zero`)
  }
  for (const b of Object.keys(d.bounds || {})) if (!BOUNDS.includes(b)) p.push(`unknown bound ${b}`)
  if (d.bounds && d.bounds.maxReasonLength > 64) p.push('bound maxReasonLength is over the 64 characters a message argument holds')
  for (const m of Object.keys(moderationData().messages)) {
    const k = (d.messages || {})[m]
    if (typeof k !== 'string' || !KEY.test(k)) p.push(`message ${m} has no locale key`)
    else keys.push(k)
  }
  for (const [loc, set] of Object.entries(catalogs || {})) for (const k of keys) if (!set.has(k)) p.push(`${k}: no ${loc} text`)
  return p
}

function validateModeration(d) {
  const problems = moderationProblems(d)
  if (problems.length) throw new Error('Moderation is invalid:\n  ' + problems.join('\n  '))
}

const data = moderationData()
const Moderation = defineEntity({
  tags: ['world-system'],
  description:
    'Moderation: a host admin can kick, ban or mute a player. A ban binds the player key, so a new name does not ' +
    'get around it; bans and mutes run out on their own unless permanent; every action is written to an audit log.',
  goal: 'Let the host of a public server remove a disruptive player (Phase 344)',
  fields: {
    id:        { type: 'uuid', primaryKey: true },
    commands:  { type: 'json', description: '{ <command>: { usage: locale key } }', defaultValue: data.commands },
    units:     { type: 'json', description: 'The duration grammar: { <unit letter>: seconds }', defaultValue: data.units },
    permanent: { type: 'string', description: 'The duration word that never runs out', defaultValue: data.permanent },
    bounds:    { type: 'json', description: 'Longest duration, list and log sizes, reason length', defaultValue: data.bounds },
    messages:  { type: 'json', description: 'The locale key of every refusal and notice', defaultValue: data.messages },
  },
})

module.exports = { GRAMMAR, COMMANDS, BOUNDS, moderationData, moderationProblems, validateModeration, Moderation }
