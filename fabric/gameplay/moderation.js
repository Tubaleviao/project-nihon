const { defineEntity } = require('@newel/core')

// Phase 344 — removing a disruptive player. Host admins kick, ban and mute from the chat; a ban binds the player's key
// (Phase 228), so a new character or a new name does not lift it. `ModerationRules` reads this table at runtime.
//
// `commands`  command -> the locale key of its usage line (both locales, listed by /help for admins only).
// `units`     duration unit -> seconds. A duration is a whole number and one unit (`30m`, `12h`, `7d`) or `permWord`.
// `maxDurationDays`  the longest dated ban or mute; anything longer is `permWord`.
// `maxBans`, `maxMutes`, `maxAuditLines`  bounds of the two lists and of the audit log (the oldest lines go first).
// `messages`  what each refusal or notice says. A `timed` one has four keys: `.perm`, `.days`, `.hours`, `.minutes`.
const MODERATION = {
  commands: {
    kick: 'chat.usage.kick', ban: 'chat.usage.ban', unban: 'chat.usage.unban',
    mute: 'chat.usage.mute', unmute: 'chat.usage.unmute', bans: 'chat.usage.bans',
  },
  units: { m: 60, h: 3600, d: 86400 },
  permWord: 'perm',
  maxDurationDays: 365,
  maxBans: 1000,
  maxMutes: 500,
  maxAuditLines: 2000,
  maxReasonLength: 64,
  messages: {
    plain: ['moderation.kicked', 'moderation.kicked_reason', 'moderation.done.kick', 'moderation.done.unban',
      'moderation.done.unmute', 'moderation.no_bans', 'moderation.bans', 'moderation.err.self', 'moderation.err.admin',
      'moderation.err.duration', 'moderation.err.too_long', 'moderation.err.full', 'moderation.err.not_listed',
      'moderation.err.not_saved'],
    timed: ['moderation.refused.banned', 'moderation.muted', 'moderation.done.ban', 'moderation.done.mute', 'moderation.ban_line'],
  },
}
const GRAMMAR_UNITS = { m: 60, h: 3600, d: 86400 }
const TIMES = ['perm', 'days', 'hours', 'minutes']
const COMMANDS = ['kick', 'ban', 'unban', 'mute', 'unmute', 'bans']

const moderationData = () => JSON.parse(JSON.stringify(MODERATION))

function moderationProblems(d) {
  const p = []
  for (const c of COMMANDS) {
    const usage = (d.commands || {})[c]
    if (typeof usage !== 'string' || usage.trim() === '') p.push(`command "${c}" has no usage key`)
  }
  for (const c of Object.keys(d.commands || {})) if (!COMMANDS.includes(c)) p.push(`unknown command "${c}"`)
  const units = Object.entries(d.units || {})
  if (!units.length) p.push('units is empty')
  for (const [u, s] of units) {
    if (!(u in GRAMMAR_UNITS)) p.push(`duration unit "${u}" is not in the grammar (${Object.keys(GRAMMAR_UNITS).join(', ')})`)
    else if (s !== GRAMMAR_UNITS[u]) p.push(`duration unit "${u}" is ${GRAMMAR_UNITS[u]} seconds`)
  }
  if (typeof d.permWord !== 'string' || !/^[a-z]+$/.test(d.permWord)) p.push('permWord must be a lower-case word')
  for (const k of ['maxDurationDays', 'maxBans', 'maxMutes', 'maxAuditLines', 'maxReasonLength']) {
    if (!(Number.isInteger(d[k]) && d[k] > 0)) p.push(`${k} must be a whole number above 0`)
  }
  if (d.maxReasonLength > 64) p.push('maxReasonLength is over the 64 characters a message argument may have')
  const m = d.messages || {}
  for (const g of ['plain', 'timed']) if (!Array.isArray(m[g]) || !m[g].length) p.push(`messages.${g} is empty`)
  return p
}

function validateModeration(d = moderationData()) {
  const p = moderationProblems(d)
  if (p.length) throw new Error(`moderation: ${p.join('; ')}`)
}

const Moderation = defineEntity({
  tags: ['world-system'],
  description:
    'How an admin removes a disruptive player: a kick ends the connection, a ban refuses the player\'s key at every ' +
    'later join until it runs out, and a mute stops their chat and private messages. Every action is written to a log.',
  goal: 'A public server can remove a disruptive player (Phase 344)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: '{ commands, units, permWord, maxDurationDays, maxBans, maxMutes, maxAuditLines, maxReasonLength, messages } (validated at fabric load)', defaultValue: MODERATION },
  },
})

module.exports = { Moderation, MODERATION, TIMES, moderationData, moderationProblems, validateModeration }
