'use strict'
// Phase 307 — validator for WorldSystem.startHour: the hour of day a new world's clock starts at.

function startHourProblems(w) {
  if (!w) return ['WorldSystem is missing']
  const h = w.startHour
  if (!(typeof h === 'number' && Number.isFinite(h) && h >= 0 && h < 24)) {
    return ['WorldSystem.startHour must be a number from 0 up to 24']
  }
  return []
}

function validateStartHour(w) {
  const problems = startHourProblems(w)
  if (problems.length) throw new Error(problems.join('\n'))
}

module.exports = { startHourProblems, validateStartHour }
