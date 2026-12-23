#!/usr/bin/env node
// Phase 344 — proves the moderation validator catches bad data, and that every message key is in both locales.
//   node tools/check_moderation.js
'use strict'
const fs = require('fs')
const path = require('path')
const m = require('../fabric/gameplay/moderation')

let failed = 0
function report(ok, label, detail) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + detail}`)
  if (!ok) failed++
}
function expect(label, change, pattern) {
  const data = m.moderationData()
  change(data)
  const problems = m.moderationProblems(data)
  report(pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p)), label, JSON.stringify(problems))
}

expect('the shipped table is valid', () => {}, null)
expect('a duration unit outside the grammar fails', (d) => { d.units.w = 604800 }, /unit "w" is not in the grammar/)
expect('a zero bound fails', (d) => { d.maxBans = 0 }, /maxBans must be/)
expect('a negative bound fails', (d) => { d.maxAuditLines = -5 }, /maxAuditLines must be/)
expect('a command with no usage key fails', (d) => { delete d.commands.mute }, /command "mute" has no usage key/)
expect('a reason longer than a message argument fails', (d) => { d.maxReasonLength = 65 }, /maxReasonLength is over/)

const csv = fs.readFileSync(path.join(__dirname, '../locale/ui.csv'), 'utf8')
const keys = new Set(csv.split('\n').map((l) => l.split(',')[0]))
const d = m.moderationData()
const wanted = [...Object.values(d.commands), ...d.messages.plain, ...d.messages.timed.flatMap((k) => m.TIMES.map((t) => `${k}.${t}`))]
const missing = wanted.filter((k) => !keys.has(k))
report(missing.length === 0, 'every usage and message key is in locale/ui.csv', missing.join(', '))
process.exit(failed ? 1 : 0)
