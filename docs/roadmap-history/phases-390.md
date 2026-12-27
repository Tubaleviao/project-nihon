# Roadmap history — Phase 390

## Phase 390 — Shared state stays bounded

The trade table never prunes and is deep-copied to every peer on each trade event; governance proposals are uncapped and never removed; market listings have no per-seller cap. Review of 2026-12-22, issues #954.

**Done (2026-12-22).** A trade that ends leaves the table (its last state is synced once, to its parties); each player is
sent only its own trades, and only when they change. The fabric holds the caps: `GovernanceSystem.limits` (open
proposals per author and in all, closed ones and decisions kept, text lengths) and `MarketSystem.maxListingsPerSeller`,
checked by `tools/check_economy.js`. A refusal tells the player why.

- Finished trades are pruned and a peer is sent only its own trades; proposals are capped and expire; a per-seller listing cap in the fabric.

**Acceptance criteria**
- `npm run validate`; suite: 1000 finished trades leave the table empty; the caps refuse the next proposal/listing.
