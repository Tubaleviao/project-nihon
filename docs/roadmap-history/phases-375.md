# Roadmap history — Phase 375

## Phase 375 — The Barber opens only at a Stylist Bench

Owner's request, 2026-12-21: the Barber button should not be in the Character window; the barber is reached only at a
built Stylist Bench. Today the Character sheet has a `BarberButton` (`ui_sheet_hud.gd`, `ui.barber_open`) beside E at
the bench (`ui_crafting.gd`).

**Done (2026-12-23):** the Character sheet has no Barber button, and the Barber window opens only from a Stylist Bench
used with E; walking out of its reach closes it. The host asks for the bench for a dye's colour as well as for a style
(`needs_stylist_bench`, nothing consumed), and the window greys the colours away from one. Tests: `barber_tests.gd` and
the harness step `barber_color_synced`, whose host now stands a bench beside the client.

- The Character sheet loses the Barber button. E at a placed Stylist Bench is the only way the Barber window opens,
  and walking out of reach closes it (as the crafting windows).
- A dye's colour change, which Phase 236 allowed away from a bench, also needs the bench in reach now (one place to
  change the look); the host checks the bench for both, the refusal `needs_stylist_bench`.

**Acceptance criteria**
- Suite: the Character sheet has no Barber button; E at a Stylist Bench opens the Barber window; out of reach it
  closes; the host refuses a colour change with a dye and no bench in reach, nothing consumed.
