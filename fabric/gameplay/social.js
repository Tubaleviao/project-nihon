const { defineEntity } = require('@newel/core')

// Phase 345 — the player's own half of moderation: a block list on the character, and letters a friend writes to a
// friend who is away. The host decides everything and never takes a sender from a client.
//
//   `block`    maxBlocked: the most characters one character may block.
//   `letters`  maxPerRecipient: letters one mailbox holds. maxPerSender: of those, from one sender.
//              maxLength: characters of one letter (never over the private chat line, `Clan.messages.maxLength`).
//              ttlSeconds: an undelivered letter older than this is dropped. friendsOnly: only friends write.

const BLOCK = { maxBlocked: 200 }
const LETTERS = { maxPerRecipient: 20, maxPerSender: 5, maxLength: 280, ttlSeconds: 14 * 86400, friendsOnly: true }

function socialData() {
  return JSON.parse(JSON.stringify({ block: BLOCK, letters: LETTERS }))
}

function socialRefs() {
  return { chatLineLimit: require('./clan').clanData().clan.messages.maxLength }
}

/** Problems with the table, as strings. */
function socialProblems(d, refs) {
  const p = []
  const bound = (at, v) => { if (!Number.isInteger(v) || v <= 0) p.push(`${at} must be a whole number above zero`) }
  bound('Social.block.maxBlocked', (d.block || {}).maxBlocked)
  const l = d.letters || {}
  for (const k of ['maxPerRecipient', 'maxPerSender', 'maxLength', 'ttlSeconds']) bound(`Social.letters.${k}`, l[k])
  if (l.maxLength > refs.chatLineLimit) p.push(`Social.letters.maxLength is over the chat line limit of ${refs.chatLineLimit}`)
  if (l.maxPerSender > l.maxPerRecipient) p.push('Social.letters.maxPerSender is over maxPerRecipient')
  if (l.friendsOnly !== true) p.push('Social.letters.friendsOnly must be true: a mailbox is between friends')
  return p
}

function validateSocial(d, refs) {
  const problems = socialProblems(d, refs)
  if (problems.length) throw new Error('Social rules are invalid:\n  ' + problems.join('\n  '))
}

const data = socialData()
const Social = defineEntity({
  tags: ['world-system'],
  description:
    'Blocking and letters: a player stops another from whispering, trading with or befriending them without the ' +
    'blocked player being told, and friends leave each other short letters that arrive on the next join.',
  goal: 'Give players their own defence against a nuisance and keep a friend reachable while away (Phase 345)',
  fields: {
    id:      { type: 'uuid', primaryKey: true },
    block:   { type: 'json', description: '{ maxBlocked }', defaultValue: data.block },
    letters: { type: 'json', description: '{ maxPerRecipient, maxPerSender, maxLength, ttlSeconds, friendsOnly }', defaultValue: data.letters },
  },
})

module.exports = { BLOCK, LETTERS, socialData, socialRefs, socialProblems, validateSocial, Social }
