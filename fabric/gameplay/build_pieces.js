const { defineEntity } = require('@newel/core')
const digBrushes = require('./dig_brushes')

// Phase 402 — the pieces a builder places with one click. A piece is a box of slabs (a tile by a STEP_HEIGHT) in its own
// frame: `width` tiles across, `depth` tiles away from the builder, `steps` slabs high, turned in quarter turns. The
// player sends a piece id, an anchor and a rotation; the host works the cells out from this table and its own ground.
//   kind      what the piece is for the tutorial and for snapping: block, wall, floor or roof
//   opening   a doorway's hole: `from` tiles in from the left edge, `width` tiles, `steps` slabs up from the floor
//   fillDown  most slabs each column of a wall reaches down to uneven ground, so no gap stays under it
// `maxCells` bounds the slabs of any piece with its fill, `minGapMs` how soon the host takes a player's next piece.
const TILE = 0.5            // m, VoxelConsts.TILE_SIZE
const STEP = 0.125          // m, VoxelConsts.STEP_HEIGHT
const KINDS = ['block', 'wall', 'floor', 'roof']
const PIECE_KEYS = ['kind', 'width', 'depth', 'steps', 'opening', 'fillDown']
const MAX_CELLS = 128
const MIN_GAP_MS = 150
// The player's body (PlayerSlice: a capsule of radius 0.25, 1.8 m tall) and the room a doorway leaves round it.
const PLAYER_FIT = { width: 0.5, height: 1.8, clearance: 0.1 }
// The first shelter: three walls and a roof cost at most this many logs.
const SHELTER = { material: 'Thornwood', maxItems: 40, pieces: { wall: 3, roof: 1 } }

const PIECES = {
  block:   { kind: 'block', width: 1, depth: 1, steps: 1 },
  wall:    { kind: 'wall', width: 4, depth: 1, steps: 20, fillDown: 8 },
  doorway: { kind: 'wall', width: 4, depth: 1, steps: 20, fillDown: 8, opening: { from: 1, width: 2, steps: 16 } },
  floor:   { kind: 'floor', width: 4, depth: 4, steps: 1 },
  roof:    { kind: 'roof', width: 4, depth: 4, steps: 1 },
}

/** Slabs of a piece on flat ground, and with every column filled down as far as it may. */
const cellsOf = (p) => p.width * p.depth * p.steps - (p.opening ? p.opening.width * p.depth * p.opening.steps : 0)
const mostCellsOf = (p) => cellsOf(p) + p.width * p.depth * (p.fillDown || 0)

function buildPiecesData() {
  return JSON.parse(JSON.stringify({ pieces: PIECES, maxCells: MAX_CELLS, minGapMs: MIN_GAP_MS, playerFit: PLAYER_FIT, shelter: SHELTER }))
}

function buildPiecesRefs() {
  const uv = digBrushes.digBrushesData().unitVolume
  return { unitVolume: uv, slab: TILE * TILE * STEP, materials: Object.keys(require('./work').FAMILIES) }
}

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)
const count = (v) => Number.isInteger(v) && v > 0

/** Problems with the piece table, as strings. */
function buildPiecesProblems(d, refs) {
  const p = []
  if (!isObj(d) || !isObj(d.pieces)) return ['pieces must be an object']
  if (!count(d.maxCells)) p.push('maxCells must be a whole number > 0')
  if (!count(d.minGapMs)) p.push('minGapMs must be a whole number > 0')
  const fit = isObj(d.playerFit) ? d.playerFit : {}
  const fits = ['width', 'height', 'clearance'].every((k) => typeof fit[k] === 'number' && fit[k] > 0)
  if (!fits) p.push('playerFit must be { width, height, clearance }, numbers > 0')
  const kinds = new Set()
  for (const [id, piece] of Object.entries(d.pieces)) {
    if (!/^[a-z][a-z_]*$/.test(id)) p.push(`pieces.${id}: an id is lower-case letters`)
    if (!isObj(piece)) { p.push(`pieces.${id} must be an object`); continue }
    for (const k of Object.keys(piece)) if (!PIECE_KEYS.includes(k)) p.push(`pieces.${id}.${k} is not a piece key`)
    if (!KINDS.includes(piece.kind)) p.push(`pieces.${id}.kind "${piece.kind}" is not one of ${KINDS.join(', ')}`)
    kinds.add(piece.kind)
    if (![piece.width, piece.depth, piece.steps].every(count)) { p.push(`pieces.${id} has no cells: width, depth and steps must be whole numbers > 0`); continue }
    if (piece.fillDown !== undefined && !(Number.isInteger(piece.fillDown) && piece.fillDown >= 0)) p.push(`pieces.${id}.fillDown must be a whole number >= 0`)
    const o = piece.opening
    if (o !== undefined) {
      if (!isObj(o) || !Number.isInteger(o.from) || o.from < 0 || !count(o.width) || !count(o.steps) || o.from + o.width > piece.width || o.steps > piece.steps) {
        p.push(`pieces.${id}.opening does not fit in the piece`)
        continue
      }
      if (fits && (o.width * TILE < fit.width + fit.clearance || o.steps * STEP < fit.height + fit.clearance)) {
        p.push(`pieces.${id}.opening is ${o.width * TILE} x ${o.steps * STEP} m, too small for the player`)
      }
    }
    if (cellsOf(piece) <= 0) p.push(`pieces.${id} has no cells: its opening takes them all`)
    if (mostCellsOf(piece) > d.maxCells) p.push(`pieces.${id} can take ${mostCellsOf(piece)} cells, over maxCells ${d.maxCells}`)
  }
  for (const k of KINDS) if (!kinds.has(k)) p.push(`no piece of kind ${k}`)
  const block = d.pieces.block
  if (!isObj(block) || cellsOf({ depth: 0, width: 0, steps: 0, ...block }) !== 1) p.push('pieces.block must be one slab')
  const s = isObj(d.shelter) ? d.shelter : {}
  if (!refs.materials.includes(s.material) || !count(s.maxItems) || !isObj(s.pieces)) p.push('shelter must be { material, maxItems, pieces }')
  else {
    let cells = 0
    for (const [id, n] of Object.entries(s.pieces)) {
      if (!isObj(d.pieces[id]) || !count(n)) { p.push(`shelter.pieces.${id} is not a piece and a count`); continue }
      cells += cellsOf(d.pieces[id]) * n
    }
    const items = Math.ceil((cells * refs.slab) / ((refs.unitVolume.overrides || {})[s.material] ?? refs.unitVolume.default))
    if (items > s.maxItems) p.push(`the shelter costs ${items} ${s.material}, over maxItems ${s.maxItems}`)
  }
  return p
}

function validateBuildPieces(d, refs) {
  const problems = buildPiecesProblems(d, refs)
  if (problems.length) throw new Error('Build pieces are invalid:\n  ' + problems.join('\n  '))
}

const BuildPieces = defineEntity({
  tags: ['world-system'],
  description:
    'The pieces a builder places with one click: a slab, a wall, a doorway, a floor and a roof, each a box of slabs turned in ' +
    'quarter turns. A wall fills down to uneven ground. The host works the cells out and places all of them or none.',
  goal: 'A wall is one click and its shape is seen before it is built (Phase 402)',
  fields: {
    id:        { type: 'uuid', primaryKey: true },
    pieces:    { type: 'json', description: '{ <piece>: { kind: block|wall|floor|roof, width and depth (tiles), steps (slabs), opening?: { from, width, steps }, fillDown?: slabs } }, in the order the piece key cycles them', defaultValue: PIECES },
    maxCells:  { type: 'integer', description: 'Most slabs any piece may take, its fill down to uneven ground included', defaultValue: MAX_CELLS },
    minGapMs:  { type: 'integer', description: 'Least milliseconds between two pieces the host takes from one player', defaultValue: MIN_GAP_MS },
    playerFit: { type: 'json', description: 'The player body a doorway must let through, and the room round it, in metres', defaultValue: PLAYER_FIT },
    shelter:   { type: 'json', description: 'What the first shelter may cost at most: { material, maxItems, pieces: { <piece>: count } }', defaultValue: SHELTER },
  },
})

module.exports = { PIECES, KINDS, buildPiecesData, buildPiecesRefs, buildPiecesProblems, validateBuildPieces, BuildPieces }
