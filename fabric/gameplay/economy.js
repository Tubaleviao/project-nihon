const { defineEntity } = require('@newel/core')

// Player-economy and social-governance systems (Phase 24). These entities are
// the fabric source of truth for the balance numbers the trade, market, and
// governance slices consume at runtime. Keeping the numbers here (not as
// GDScript constants) preserves the fabric-first rule: a balance change is a
// single-source edit that regenerates GameData rather than a hand-edited
// constant buried in a slice.

// Phase 390 — the caps that keep shared state bounded must all be there: positive whole numbers a host can afford to
// send to every player. Returns a list of problems.
const LIMIT_MAX = { openPerAuthor: 100, open: 500, closedKept: 500, decisionsKept: 1000, titleChars: 500, bodyChars: 8000 }
function economyProblems(entities) {
  const value = (e, k) => entities[e] && entities[e].fields[k] && entities[e].fields[k].defaultValue
  const problems = []
  const cap = (label, v, max) => {
    if (!(Number.isInteger(v) && v >= 1 && v <= max)) problems.push(`${label} must be a whole number from 1 to ${max}`)
  }
  cap('MarketSystem.maxListingsPerSeller', value('MarketSystem', 'maxListingsPerSeller'), 200)
  const limits = value('GovernanceSystem', 'limits') || {}
  for (const [k, max] of Object.entries(LIMIT_MAX)) cap(`GovernanceSystem.limits.${k}`, limits[k], max)
  for (const k of Object.keys(limits)) if (!(k in LIMIT_MAX)) problems.push(`GovernanceSystem.limits.${k} is unknown`)
  if (limits.openPerAuthor > limits.open) problems.push('GovernanceSystem.limits.openPerAuthor is over limits.open')
  return problems
}
function validateEconomy(entities) {
  const problems = economyProblems(entities)
  if (problems.length) throw new Error('Economy validation failed:\n  ' + problems.join('\n  '))
}

module.exports = {

  // ─── TradeSystem ───────────────────────────────────────────────────────────
  TradeSystem: defineEntity({
    tags: ['world-system'],
    description:
      'Defines the rules governing player-to-player trade. A trade is a two-party ' +
      'session: each side proposes what they give and want, either may counter-offer, ' +
      'and the exchange commits only when both accept. A broker fee is withheld from ' +
      'the goods a player receives, scaled by their commercial skill tier.',
    goal: 'Ground the EconomyIsPlayerDriven principle in concrete trade mechanics whose balance numbers live in the design bible',
    fields: {
      id: { type: 'uuid', primaryKey: true },
      feeSkill: {
        type: 'string',
        description: 'Social skill whose tier sets the broker fee on player trades. Trade (commercial acumen) — not Diplomacy, which the fabric scopes to NPC factions only.',
        defaultValue: 'Trade',
      },
      brokerFee: {
        type: 'json',
        description: 'Skill tier → fraction of received goods withheld as a broker fee. Higher tier lowers the fee; a master trades tax-free.',
        defaultValue: {
          novice: 0.10,
          apprentice: 0.08,
          journeyman: 0.05,
          expert: 0.02,
          master: 0.0,
        },
      },
    },
    behaviors: {
      resolveExchange: {
        description: 'Commit a trade whose two parties have both accepted',
        rules: [
          'The exchange transfers each party\u2019s give into the counterparty\u2019s inventory',
          'The receiving player\u2019s goods are reduced by the broker fee for their feeSkill tier',
          'A trade with insufficient goods on either side fails without partial transfer',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── MarketSystem ──────────────────────────────────────────────────────────
  MarketSystem: defineEntity({
    tags: ['world-system'],
    description:
      'Defines the rules of the persistent player-run market. Players list items at a ' +
      'price; others browse and buy; listings expire after a configurable duration. ' +
      'Listing deadlines are wall-clock timestamps so a saved listing keeps its real ' +
      'deadline across sessions.',
    goal: 'Make the market a real, persistent economic venue whose expiry window is a single-source balance value',
    fields: {
      id: { type: 'uuid', primaryKey: true },
      defaultExpirySeconds: {
        type: 'integer',
        description: 'Default listing lifetime in seconds before it expires and is removed',
        defaultValue: 3600,
      },
      maxListingsPerSeller: {
        type: 'integer',
        description: 'Listings one seller may have at a time (Phase 390): every listing is sent to every player',
        defaultValue: 20,
      },
    },
    behaviors: {
      expireListings: {
        description: 'Remove listings whose wall-clock deadline has passed',
        rules: [
          'Deadlines are Unix-epoch wall-clock timestamps, not process uptime',
          'A listing past its deadline is not browsable and cannot be purchased',
          'Expiry emits a market_listing_expired event for each removed listing',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── GovernanceSystem ──────────────────────────────────────────────────────
  GovernanceSystem: defineEntity({
    tags: ['world-system'],
    description:
      'Defines the rules of in-game community governance. Players submit proposals, ' +
      'others vote, and a proposal ratifies only once a quorum of distinct voters has ' +
      'cast ballots within a voting window and a threshold fraction favour the change. ' +
      'The proposal author cannot vote on their own proposal.',
    goal: 'Ground the CommunityOwnsTheFuture principle in anti-gaming governance mechanics (quorum, window, no self-vote)',
    fields: {
      id: { type: 'uuid', primaryKey: true },
      ratification: {
        type: 'json',
        description: 'Ratification parameters: threshold (fraction of cast votes that must favour), quorum (minimum distinct voters), windowSeconds (voting window before the proposal closes).',
        defaultValue: {
          threshold: 0.6,
          quorum: 3,
          windowSeconds: 86400,
        },
      },
      limits: {
        type: 'json',
        description: 'What a host keeps (Phase 390): open proposals per author and in all, closed proposals and decisions kept (oldest dropped first), and the length of a title and a text.',
        defaultValue: { openPerAuthor: 3, open: 60, closedKept: 40, decisionsKept: 200, titleChars: 120, bodyChars: 2000 },
      },
      guildMinTier: {
        type: 'string',
        description: 'Minimum Leadership tier required to form a guild',
        defaultValue: 'apprentice',
      },
      guildSettlementLimit: {
        type: 'integer',
        description: 'Settlements one guild may hold (Phase 139); mirrors Settlement rules.guildMaxSettlements',
        defaultValue: 1,
      },
      settlementRuleChanges: {
        type: 'json',
        description: 'Settlement rules a proposal may change once ratified (Phase 139); the founder cannot change them alone',
        defaultValue: ['tiers.claimRadius', 'roles', 'stockpile', 'abandonAfterDays'],
      },
      status: {
        type: 'enum',
        values: ['proposed', 'accepted', 'superseded', 'expired'],
        description: 'Lifecycle of a proposal: open for voting, ratified, replaced, or lapsed past its window',
      },
    },
    relations: {
      settlement: { name: 'settlement', kind: 'hasOne', target: 'Settlement' },
    },
    stateMachine: {
      field: 'status',
      initial: 'proposed',
      states: {
        proposed:   'Proposal is open for community voting within its window',
        accepted:   'Proposal ratified and recorded in the decisions log',
        superseded: { description: 'Proposal replaced by a newer one', terminal: true },
        expired:    { description: 'Voting window lapsed without ratification', terminal: true },
      },
      transitions: [
        { from: 'proposed',              to: 'accepted',   trigger: 'ratify' },
        { from: 'proposed',              to: 'expired',    trigger: 'expire' },
        { from: ['proposed', 'accepted'], to: 'superseded', trigger: 'supersede' },
      ],
    },
    behaviors: {
      ratify: {
        description: 'Ratify a proposal that has met quorum, threshold, and window',
        rules: [
          'The proposal author may not vote on their own proposal',
          'Ratification requires at least quorum distinct voters',
          'Votes after the voting window closes are rejected',
          'A ratified proposal is recorded in the runtime decisions log',
        ],
        auth: { roles: ['maintainer'] },
      },
      formGuildSettlement: {
        description: 'A guild takes a Settlement as its seat',
        rules: [
          'A guild may hold at most guildSettlementLimit settlements',
          'The settlement founder must consent; the guild\'s members then share its Stockpile by settlement role',
          'Changes to a held settlement\'s rules (settlementRuleChanges) are proposals ratified by the settlement\'s members',
        ],
        auth: { roles: ['maintainer'] },
      },
      expire: {
        description: 'Close a proposal whose voting window has lapsed without ratification',
        rules: [
          'A proposal past its window deadline transitions to expired',
          'Expired proposals no longer accept votes',
        ],
        auth: { roles: ['maintainer'] },
      },
      supersede: {
        description: 'Mark a proposal as replaced by a newer one',
        rules: [
          'A replacement proposal must be ratified first',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

}

// Not entities: kept off the enumerable exports so nothing iterates them as such.
Object.defineProperty(module.exports, 'economyProblems', { value: economyProblems })
Object.defineProperty(module.exports, 'validateEconomy', { value: validateEconomy })
