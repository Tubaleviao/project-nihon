const { defineEntity } = require('@newel/core')

// Phase 351 — a sign is a placed board that carries a short text (StationPlacement type `sign`). Its owner, or
// any member of the owner's clan for a clan's sign, writes on it; everyone near reads it. The host holds the text.
//
//   maxLines, maxCharsPerLine   the board's size in text; never over a book's page (Writing's BOOK_PAGE)
//   editsPerMinute              how often one player may change signs
//   reachMetres                 how near a writer stands
//   labelMetres                 how far the text is drawn from

const SIGNS = {
  stationType: 'sign', placementItem: 'Sign',
  maxLines: 4, maxCharsPerLine: 24, editsPerMinute: 6, reachMetres: 3, labelMetres: 24,
}

function signsData() { return JSON.parse(JSON.stringify(SIGNS)) }

function signsRefs() {
  return { bookPage: require('./writing').BOOK_PAGE, stationTypes: Object.keys(require('./stations').stationsData().stations) }
}

/** Problems with the sign table, as strings. */
function signsProblems(d, refs) {
  const p = []
  for (const k of ['maxLines', 'maxCharsPerLine', 'editsPerMinute', 'reachMetres', 'labelMetres']) {
    if (!Number.isInteger(d[k]) || d[k] <= 0) p.push(`Signs.${k} must be a whole number above zero`)
  }
  if (d.maxLines > refs.bookPage.lines) p.push(`Signs.maxLines is over a book's ${refs.bookPage.lines} lines`)
  if (d.maxCharsPerLine > refs.bookPage.charsPerLine) p.push(`Signs.maxCharsPerLine is over a book's ${refs.bookPage.charsPerLine} characters`)
  if (!refs.stationTypes.includes(d.stationType)) p.push(`Signs.stationType "${d.stationType}" is not a placeable station type`)
  return p
}

function validateSigns(d, refs) {
  const problems = signsProblems(d, refs)
  if (problems.length) throw new Error('Sign rules are invalid:\n  ' + problems.join('\n  '))
}

const Signs = defineEntity({
  tags: ['world-system'],
  description: 'Signs: a placed board with a short text its owner writes and everyone near can read.',
  goal: 'Let a settlement name itself, a road say where it goes and a shop say what it sells (Phase 351)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: '{ stationType, placementItem, maxLines, maxCharsPerLine, editsPerMinute, reachMetres, labelMetres }', defaultValue: signsData() },
  },
})

module.exports = { SIGNS, signsData, signsRefs, signsProblems, validateSigns, Signs }
