# Roadmap history — Phase 340

## Phase 340 — Fighting teaches: combat skills earn XP, and every skill's XP source is audited (done)

Filed by autopilot on 2026-12-16. Every runtime XP grant goes through `WorkSkills.grant` from the `WORK` table in
`fabric/gameplay/work.js`, and that table has no combat row: Swordsmanship, Shieldcraft and Unarmed are read
(`combat_wiring.gd` `_skill_tier_of` gates Phase 229's abilities) but nothing ever grants them, so every ability above
novice is out of reach except through character import or an admin grant. The same is true of 13 more skills (see
341–343); this phase adds the audit that keeps it from happening again.

- Fabric: a `combat` block in `WORK` mapping each melee equipment category to its skill (sword, longsword, knife →
  Swordsmanship; bare hands → Unarmed; shield worn in the off hand → Shieldcraft), with XP per landed hit scaled by the
  target creature's level band and a kill bonus; a per-target cap (XP from one creature instance stops after its kill
  or after N hits, whichever is first) so a creature that cannot die is not a farm. A validator rule (in
  `tools/check_work.js`, with its CI step) rejects a category with no skill,
  a skill that is not a combat skill and a zero or negative XP.
- Runtime (host only): the impact that resolves a hit on a creature (`combat_round_resolved` / the impact queue) grants
  the wielder's skill through `WorkSkills.grant` with the fabric row; a kill adds the bonus; a hit taken by a player
  wearing a shield with wear left grants Shieldcraft. Hits on other players, on a creature inside a newcomer ground
  the attacker is not new to, and refused or rate-limited swings grant nothing. A client never reports its own XP.
- The skill-XP source audit: a suite test walks every skill entity in `fabric/gameplay/skills/` and fails unless it is
  granted by a `WORK` row the runtime wires (the existing `WorkSkills.UNWIRED` check) or listed in a new fabric table
  `SKILLS_WITHOUT_SOURCE` with a reason and the phase meant to add its source. The table starts with the skills 341–343
  have not reached yet and every later phase removes its rows; a listed skill that gains a source fails the test until
  the row is removed.
- The skill page (Phase 272) shows how a combat skill is earned, from a content key per row, in both locales.

**Acceptance criteria** (done: `fabric/gameplay/work.js` `COMBAT` and `SKILLS_WITHOUT_SOURCE`, `tools/check_work.js`,
`src/battle/combat_xp.gd`, `src/tests/suites/combat_xp_tests.gd`, `src/tests/net_harness_combat_xp.gd`; inside a newcomer ground the
XP is paid only while the skill is at novice, the reading of "a newcomer ground the attacker is not new to")
- `npm run validate` / `check-drift` pass; the new validator check rejects its three bad tables in CI.
- Suite (host): a landed sword hit on a creature grants Swordsmanship by the fabric row; bare hands grant Unarmed; a
  kill adds the bonus once; a hit on a player, a refused swing and hits past the per-target cap grant nothing; a
  client-side grant call does nothing (`is_authoritative` false).
- Suite (host): a hit taken while a shield with wear left is worn grants Shieldcraft; a broken shield grants none.
- Suite: a character granted enough Swordsmanship XP for apprentice passes the Phase 229 ability gate that refused it
  before (end to end through `on_ability_intent`).
- Suite: the skill-XP source audit passes, and fails (fixture) for a skill with neither a wired row nor a
  `SKILLS_WITHOUT_SOURCE` entry, and for a listed skill that is granted.
- Net harness step: a client fights a creature to the kill and its synced Swordsmanship XP rises by the expected amount.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.
