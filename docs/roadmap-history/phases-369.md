# Roadmap history — Phase 369

## Phase 369 — A tutorial step already done is skipped

Owner's playtest, 2026-12-21: smithing was learned before the tutorial step that asks for it appeared, and when it
appeared the tutorial was stuck. Steps complete only on events (`TutorialSlice.note_event`, fed by
`tutorial_wiring.gd`; smithing is `technology_researched` from `_on_tech_unlocked`), so an event that fired while the
step was not yet eligible is lost. The facts check that exists (`TutorialRules.facts_complete` / `ids_satisfied`) runs
only once, from `seed_from_player`, on a fresh tutorial. Done: on every `tutorial_changed` (a step done, the save loaded, a restart)
`TutorialWiring.pass_met_steps` builds the player's facts (`facts_of`: the pack, the record's technologies, worn slots,
waystones and skill tiers, the stations near the player, the bed and its shelter) and `TutorialSlice.complete_met`
passes every eligible step they meet, then the ones that come up after them (`TutorialRules.met_ids`).
`TutorialRules.FACT_KINDS` and `EVENT_ONLY_KINDS` split the fabric trigger kinds; `creature_killed` is event-only, as no
record keeps kills.

- Whenever a step becomes current (after a completion, on load, after Restart tutorial), the wiring rebuilds the
  player's facts (technologies, items held, stations placed, skills, the same sources `seed_from_player` reads) and
  completes the step at once when its goal is already met, then checks the next one, so a run of met steps is passed
  in one go.
- Every step kind that can be met before it shows has a fact source; a kind that cannot (a one-off action such as
  opening a window) is listed in the rules as event-only, and a suite audit fails on a kind with neither.

**Acceptance criteria**
- Suite: a character with smithing researched before the smithing step is eligible sees the step completed when it
  becomes current; two met steps in a row both complete; a step not met stays current; every step kind is a fact kind
  or listed event-only.
