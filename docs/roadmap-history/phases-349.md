# Phase 349 — Accessibility: interface scale, sound captions and colour-safe markers

Filed by autopilot on 2026-12-17. The options window (Phase 225, Game tab since Phase 327) has graphics, audio and
language settings but nothing for a player who cannot read small text, cannot hear, or cannot tell red from green.
Every sound already goes through one call (`Sound.play`, `src/audio/sound_player.gd`, with a `trace` for tests),
so captions need no per-system work; the fight readout (Phase 312/321), the friends list's online dot (Phase 336)
and the health and stamina bars all pick their colours in code.

- **Interface scale.** A `nihon/ui/scale` setting (0.75–2.0, step 0.25, default 1.0) in the Game tab, saved with the
  other settings and applied through the root window's `content_scale_factor`, so every window, the HUD and the
  tutorial panel scale together. Phase 328's "windows fit the game window" clamp runs on the scaled size: at 2.0 in a
  1280×720 window no window is cut off.
- **Sound captions.** A `nihon/ui/captions` toggle (off by default). When on, a caption strip lists recent sounds the
  listener can hear: each fabric sound event gains an optional `caption` content key (`caption.<event>`, in both
  locales; footsteps and UI clicks have none and are never captioned) and a direction arrow (left, right, behind) from
  the emitter's position relative to the camera. Captions of one event merge with a count, fade after a few seconds,
  and at most five show at once. `tools/check_sounds.js` rejects a caption key missing from either locale column.
- **Colour-safe markers.** A `nihon/ui/palette` setting (`default`, `deuteranopia`, `protanopia`, `tritanopia`) read by
  one `src/ui/ui_palette.gd` (pure: role → colour) that the health, stamina and creature HP bars, damage numbers,
  the friends list's online dot and the trade and friend request cards ask instead of hard-coded colours. Each
  palette's roles that must be told apart (hostile/friendly, damage dealt/taken, online/offline) differ by a
  minimum contrast checked in the suite, and every role is also told by shape or text (an icon or a label), not by
  colour alone.
- Every new label is a UI key in `en` and `pt_BR`; the dedicated server and headless boots build no caption strip.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_sounds.js` rejects a caption key missing from a locale
  (its check script proves it).
- Suite: the scale setting saves, reloads and sets `content_scale_factor`; at every scale step in a 1280×720 window
  each window's rect fits the visible area (the Phase 328 clamp test, run per scale).
- Suite (through `Sound.trace`): with captions on, a captioned event within hearing range adds one caption with the
  right key and direction, a repeat merges into a count, an uncaptioned event (a footstep) and one beyond
  `maxDistance` add none, and a sixth caption drops the oldest; with captions off nothing is built.
- Suite: `UiPalette` returns a colour for every role in every palette; the told-apart pairs meet the contrast
  minimum in each palette; a grep audit finds no hard-coded `Color(` in the bar, damage-number and online-dot code.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

**Built:**
- `ui_scale` (`nihon/ui/scale`), `captions` (`nihon/ui/captions`) and `palette` (`nihon/ui/palette`) in the Game tab.
  The options window, controls list, main menu and creation screen scroll instead of being cut off at a large scale;
  the Game tab's switches sit two to a line, and the tutorial panel moves beside the minimap when there is no room under it.
- `src/ui/caption_strip.gd`, fed by `Sound.planned`; nine sound events carry a `caption` key that
  `tools/check_sounds.js` requires in both locales.
- `src/ui/ui_palette.gd` — the palettes; told-apart pairs meet a 1.5:1 contrast and are also told by text or shape
  ("- " on damage taken, `[*]` / `[ ]` beside Online / Offline).
- The game has no stamina bar, so the `stamina_bar` role exists but nothing draws it yet.
- Tests: `src/tests/suites/accessibility_tests.gd`.
