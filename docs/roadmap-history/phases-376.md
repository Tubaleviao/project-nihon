# Roadmap history — Phase 376

## Phase 376 — Your bed and your benches on the world map

Owner's request, 2026-12-21: the player should see their bed and the benches they built on the world map. The map
(`src/ui/map_window.gd`, `_draw_markers`) draws the player, Home (the respawn point), waystones, claims and waypoints.
A client's station list carries no owner (`get_station_data(with_owner=false)`), so it cannot tell its own.

**Done (2026-12-23):** once a second, when a station came or went or a player joined, the host tells each remote player
their own stations (`own_stations`: type and position, at most 64) on the owner-only channel
(`StationWiring.push_own_views`); the bed keeps its own sync. The world map draws each with its item icon, the bed on a
bed-coloured disc and with an arrow when off screen, and names the one under the cursor; the minimap draws the bed.
The map's "Home" and "Waystone" labels are translated now. Tests: `station_placement_tests.gd` and the harness step
`station_from_hotbar` (the client is told its bench and not the host player's, and the other way round).

- The host sends the owner a list of their own placed stations (type and position, no other player's), on join and on
  place or dismantle, through the own view (the Phase 268 `apply_own_view` path), and the bed it already syncs
  (`bed_synced`).
- The map draws the bed with a bed marker and each own station with its station's icon (Phase 366) and its name on
  hover; on the minimap, only the bed. Other players' stations are never sent.

**Acceptance criteria**
- Suite: after placing two benches and a bed, the client's own view lists both benches and the bed; a dismantle
  removes one; another player's bench is not in it; the map's marker list has one entry per own station and the bed.
- Net harness: a second client never receives the first client's station list.
