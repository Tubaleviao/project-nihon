# Roadmap history — Phase 236

## Phase 236 — Changing hair style and colour: scissors and dye, at a Stylist Bench (done)

Decided by the owner on 2026-11-06 (Deferred): not the creation screen, but a separate screen, open
only to a player who has crafted scissors (style) or dye (colour). Un-parked on 2026-12-17, when the owner added
that a hair style is changed only at a **Stylist Bench**, a placed station like the Writing Station (Phase 332).

- **Fabric first** (separate PR): scissors (smithing, worn on use, durability) and dyes (alchemy,
  one per colour family, consumed on use), with their recipes, technologies and the hair styles and
  colours each unlocks. Styles and colours are the ones the creation screen already offers (Phase
  181); no new art. A `StylistBench` item, built at a carpentry bench (recipe, technology and its writing in
  the same shape as `RecipeWritingStation`) and a `stylist bench` entry in `fabric/gameplay/stations.js`, placed
  like any station, no gear tier. A placeholder model at its key lands with it (placeholder rule).
- **Runtime:** a **Barber** window, opened from the Character window, shows the styles and colours. A style
  needs scissors in the inventory **and** a placed Stylist Bench within station reach; a colour needs the
  matching dye. E at a Stylist Bench also opens the Barber window. The client sends the choice; the host checks
  the item and, for a style, the bench in reach (the host's own station lookup, never a client claim), wears the
  scissors or consumes the dye, updates the character's appearance and syncs it to peers in range. A choice
  without the item, a style away from a bench, or a style or colour not in the table, is refused. Away from a
  bench the style list is shown greyed with the reason.
- The doll in the Character window and the player's body in the world show the change at once.
- Labels and refusals (`needs_scissors`, `needs_dye`, `needs_stylist_bench`) are `I18n.t()` keys in `en` and
  `pt_BR`; the bench refusal uses `writing.refused.station_required`'s pattern (`{0}` = the station's content key).

**Acceptance criteria** (done: `fabric/gameplay/barber.js`, `tools/check_barber.js`, `src/character/barber_{rules,slice}.gd`,
`src/ui/barber_window.gd`, `src/tests/suites/barber_tests.gd`, `src/tests/net_harness_barber.gd`)
- `npm run validate` and `check-drift` pass; a `tools/check_barber.js` rejects a dye whose colour is
  not a creation colour and a fabric without a `stylist bench` station and its placement item, and CI runs it.
- A suite test changes the hair style with scissors at a Stylist Bench (durability drops by one) and the colour
  with a dye (one dye consumed), and asserts the appearance saved on the character is the new one.
- A suite test asserts the host refuses a style change without scissors, a style change with scissors but no
  Stylist Bench in reach (nothing worn, appearance unchanged), a colour change without the matching dye, and a
  style or colour id not in the table.
- A suite test asserts the Stylist Bench is built at a carpentry bench and placed like the other stations.
- A suite test asserts every Barber label and refusal key exists in both `en` and `pt_BR`.
- A net harness step: a client changes its hair colour and a second viewer sees the new colour on
  that body (the harness runs one client process, so the viewer is the host, whose record tells every peer in range).

Related: #356 (confirm the hair/eye/beard colour-mask mapping against the production art) checks the same colour
regions a dye changes.
