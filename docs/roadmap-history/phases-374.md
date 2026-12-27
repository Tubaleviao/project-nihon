# Roadmap history — Phase 374

## Phase 374 — Respawn moves to the game options

Owner's request, 2026-12-21: the respawn button should not be in the attributes window but in the game options menu.
Today it is the first entry of the Character sheet's own row (`ui_sheet_hud.gd`, `structure.respawn_button`, sends
`/respawn`).

**Done (2026-12-23):** the options window's Game tab has a Respawn button, shown only in a world, that asks first
(`options.respawn_ask`), then closes the Esc menu and sends the same `/respawn` line, so the host's cooldown and
destination rules are untouched. The Character sheet keeps only the two build-as buttons. The Game tab is taller, still
inside a 648 px viewport. The playtest bot sends the command itself, as before. Test: `pause_menu_tests.gd`.

- The Character sheet loses the respawn button (the build-as buttons stay). The options window's Game tab gets a
  Respawn button, shown only in a world (as the Controls button), that asks to confirm, closes the menu and sends the
  same `/respawn` intent. The host's checks are unchanged.
- The playtest bot's `tower` step, which uses `/respawn`, keeps working.

**Acceptance criteria**
- Suite: the Character sheet has no respawn button; the Game tab has one in a world and none on the main menu;
  confirming sends one `/respawn`; its label and confirmation are keys in every locale.
