# Roadmap history — Phase 225

## Phase 225 — The options window

Settings exist in scattered places (language since Phase 131, the tutorial switch since Phase 186,
admin-only tools). They get one window, reachable from the main menu and the Esc menu.

- **Sound**: master, music, effects volume (audio buses).
- **Graphics**: window mode, resolution, VSync, view distance (the near/far ring policy), FPS cap,
  render scale with FSR 2 upscaling (Godot's built-in `Viewport.scaling_3d_mode`), and terrain
  quality (Phase 242's triplanar fallback, Phase 243's LOD rings, Phase 247's ground cover, each
  read once those phases land).
- **Game**: language, tutorial on/off and reset, mouse sensitivity and invert, controls list.
- Saved to the existing user settings file and applied at once. Language follows the CLAUDE.md
  order: saved preference, then OS locale, then `en`.

**Status (2026-11-13): done.** `src/core/game_settings.gd` (spec, validation, save under `options` in
`user://settings.json`, apply) and `src/ui/options_window.gd` (Sound / Graphics / Game tabs), opened from the
main menu and the Esc menu. View distance sets `nihon/graphics/lod_rings`, terrain quality sets
`nihon/graphics/terrain_quality`; render scale and FSR 2 set the root viewport's `scaling_3d_*`; the Music and
Effects buses are created on first use. Only saved options are applied at boot, so a fresh install keeps the
engine's own window and scale. Phase 247's ground-cover option waits for that phase (it adds a `SPEC` entry).

**Acceptance criteria**
- [x] A suite test changes each setting, saves, reloads the settings in a fresh object and reads back the
  same values, and asserts the change was applied (bus volume, `TranslationServer` locale, tutorial
  flag). (`options_tests.gd`)
- [x] A suite test asserts every options label is a key in both `en` and `pt_BR`.
