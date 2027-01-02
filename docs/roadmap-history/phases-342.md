# Roadmap history — Phase 342

## Phase 342 — Exploring, trading and leading earn XP: Navigation, Cartography, Trade and Leadership

Filed by autopilot on 2026-12-16. Four more skills are read or shown but never granted. Leadership is the worst case:
`ProposalSlice.can_form_guild` gates guild formation on an apprentice Leadership tier that no player can reach. Trade's
tier sets the broker fee (`TradeSystem.brokerFee`), so every player pays the novice fee for ever. Navigation and
Cartography have no source at all, and the explored-chunk set is client-only (`revealed_store.gd`), so it cannot be
the host's record.

- Fabric: `WORK` rows for `discover` (Cartography: the first time a character's authoritative position enters a coarse
  discovery cell, e.g. 256 m), `voyage` (Navigation: per kilometre crossed driving a Phase 234 vehicle, capped per
  in-game hour), `trade` (Trade: a completed trade or a market sale, with a per-partner daily cap so two friends
  trading one stone back and forth earn little) and `lead` (Leadership: a clan member recruited, a proposal of the
  character's ratified). Each row has its cap in the fabric; the validator rejects a row with no cap.
- Runtime (host): a per-character discovered-cell set kept with the character record (bounded, persisted with a schema
  bump and a migration that starts old saves empty) and fed from the host's own positions, never from the client's
  revealed set; vehicle distance from the host's mount simulation; `trade_completed` and `market_listing_purchased`
  grant Trade to both sides / the seller; `proposal_ratified` and clan joins grant Leadership to the proposer / the
  inviter. All through `WorkSkills.grant`. The four skills leave Phase 340's `SKILLS_WITHOUT_SOURCE` table.
- Exploit closes: no Cartography from a teleport, a waystone jump or a respawn into a never-visited cell (only walked,
  ridden or flown entry counts); no Trade XP from a trade whose two sides are the same player's characters (same key
  fingerprint); no Leadership XP for a recruit who leaves and rejoins within the cap window.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; the validator rejects a row with no cap (CI check script).
- Suite (host): walking into a new discovery cell grants Cartography once; re-entering, a waystone jump and a respawn
  grant none; the set survives a save and load, an old save loads empty, and the set's size is bounded.
- Suite (host): a vehicle voyage grants Navigation per kilometre up to the cap; walking grants none.
- Suite (host): a completed trade grants Trade to both sides; a second trade with the same partner past the daily cap
  and a trade between two characters of one key grant none; a market sale grants the seller.
- Suite (host): a ratified proposal grants its proposer Leadership; enough Leadership makes `can_form_guild` true end
  to end; a leave-and-rejoin recruit grants nothing the second time.
- Suite: the Phase 340 audit passes with the four skills removed from `SKILLS_WITHOUT_SOURCE`.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

**Done**
- Fabric: `discover`, `voyage`, `trade` and `lead` rows in `WORK`, each with a `cap` (`CAPPED_KINDS` in
  `fabric/gameplay/work.js` says what it counts); `tools/check_work.js` proves a row without one is refused. The four
  skills left `SKILLS_WITHOUT_SOURCE`.
- Runtime: `src/character/deeds_wiring.gd` reads the host's own state and grants through `WorkSkills.grant`;
  `src/character/deeds.gd` keeps what was already paid in the character's record (`deeds`, record version 3, bounded).
- A cell counts when the body travels into it from the cell it was last seen in. `MotionGuard.jumps` counts the arrivals
  that were no travel (host teleports, waystones, respawns); a move over 256 m in half a second is one too.
- `cap` periods are in-game days. The spec asked for an hourly voyage cap, but an in-game hour is one real minute and no
  boat covers a kilometre in it, so that cap could never be reached: it is 4 km per in-game day.
- A recruit pays again after 30 in-game days, to the inviter and for the clan, so another officer inviting them back
  earns nothing. An inviter who left the clan is not paid. Partners and recruits are counted by account.
- A trade in which neither side gave anything pays nothing.
- A ratified proposal pays only when it still carries with one vote per player and none from the author's other
  characters.
- The listen host's broker fee follows its recorded Trade tier.
- A clan remembers who sent each invite (`inviters`; inviting again keeps the first inviter); an invite saved before this phase credits nobody.
- A seller, an author or an inviter who is away is paid in their saved record.
- Tests: `src/tests/suites/deeds_tests.gd`.
