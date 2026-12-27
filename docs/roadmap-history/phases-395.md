# Roadmap history — Phase 395

## Phase 395 — Traders see their pack after a trade

Traders' packs are not pushed to the client after a trade, so it shows the old inventory until something else syncs it. Review of 2026-12-22, issues #969.

**Done (2026-12-22).** `TradeSlice` pushes each remote party's pack (`inventory_synced`, to its owner's peer alone) when the exchange commits, before the trade's own packets, so a client that hears "completed" already has its goods. The suite covers two clients trading with each other; the harness step `trade_packs_match` has the host and the client read the client's pack at the moment the trade completes and compares them item by item.

- Resolving a trade pushes both parties' inventories.

**Acceptance criteria**
- Harness: both clients' packs match the host right after a trade.
