# Roadmap history — Phase 382

## Phase 382 — Trades cannot create or steal goods

Two Critical findings of the 2026-12-22 review. A negative quantity in an offer adds items instead of taking them, and an accept survives a changed offer, so a player can take the partner's goods for nothing. Review of 2026-12-22, issues #944, #945.

Done: `TradeSlice._set_offer` is the one place an offer is written. `clean_counts` refuses quantities that are not whole
numbers of at least 1 (and bounds an offer's size), a changed offer clears both accepts (the same offer again, or a first
offer of nothing, does not, so one press from each side ends), and the exchange checks each side's `want` against the other's `give`.
An accept carries the revision of the partner's offer its sender saw (`seen_rev`), so one that crosses a swap on the
wire is refused too; the accept's new field bumps `PROTOCOL_VERSION` to 5. Harness step `trade_tampered_refused`.

- The host rejects any trade intent whose quantities are not positive integers, and `consume_items_with_durability` refuses a negative count.
- `propose` and `counter_offer` clear both sides' `accepted`; resolving a trade checks both `give` and `want` against both packs.

**Acceptance criteria**
- Suite: a negative or zero quantity is refused and no pack changes; swap-after-accept leaves both packs unchanged until both accept the new offer.
- `tools/net_harness.sh`: a two-client trade with a tampered offer is refused.
