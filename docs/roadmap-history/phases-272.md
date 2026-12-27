# Roadmap history — Phase 272

## Phase 272 — A skill's own page, and where the player's focus went

- **Details window:** selecting a skill node opens its page: name, description, level and XP with a
  bar to the next level, what the next tiers unlock (passive or active), what trains it (the work
  kinds of Phase 207 and the recipes, creatures or materials that give it XP), the professions it
  leads to, and the player's focus on it with the bonus it gives now.
- **Focus:** the host counts, per player and per skill, the **active minutes** in the last
  `FocusWindow` of play time (fabric, default 1 hour): a minute counts for a skill when the player
  earned host-granted XP in that skill during it (one minute can count for several skills). It is
  play time, not wall-clock time: time logged off neither adds focus nor ages it. Minutes older
  than the window drop out.
- **The dedication bonus:** XP granted in a skill is multiplied by
  `1 + maxBonus × activeMinutes(skill) / windowMinutes` (fabric, default `maxBonus` 0.25), so one
  straight hour on one skill earns +25% in it and half an hour earns +12.5%. It is a bonus only: a skill
  with no focus earns the normal rate, never less, so trying something new costs nothing. The host
  applies it once, in `grant_skill_xp`, so every XP source gets it and none gets it twice.
  `grant_skill_xp` takes whole XP and many grants are 1 or 2, so the bonus's fraction is carried per
  player and skill (persisted with focus) and paid when it reaches a whole point, instead of being
  rounded away.
- **Display:** the details page and the wheel's centre show focus as shares by skill, grouped by the
  skill categories (combat, crafting, magic, exploration, social, gathering; Phase 274), so a player who spent
  the evening forging sees Smithing lead and the Blacksmith side of the wheel light up.
- A newly unlocked node pulses on the wheel and the toast (Phase 260) opens its page.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass with `FocusWindow` and `maxBonus` in the fabric; the
  validator rejects a negative bonus and a window of zero.
- Suite tests: the page's level and XP match the skill state; a minute with XP in a skill counts once
  for it; minutes older than the window drop out and time logged off does not age them; the
  multiplier is 1 with no focus, `1 + maxBonus` with a full window on one skill and never below 1; a
  grant is multiplied exactly once; 100 grants of 2 XP at +25% pay exactly 250 XP (the fraction is
  carried); focus is synced only to its own player; an unlock emits the toast
  that opens its page.
- Every new string is in both locales.
