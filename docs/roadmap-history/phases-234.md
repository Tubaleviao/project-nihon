# Roadmap history — Phase 234

## Phase 234 — Boats: crossing lakes, rivers and the sea

Deferred "Fast travel beyond waystones" names roads and boats. With lakes and rivers (Phase 217),
water is now the main obstacle on foot, and ground mounts (Phase 216) refuse it.

- **Fabric first** (separate PR): a raft (wood and fibre, carpentry, early tier) and a boat (planks
  and nails, later tier) as placeable vehicles, with speed on water, seats, durability, the water
  depth each needs, and their recipes and technologies. A `tools/check_*.js` proves the table rejects
  a vehicle with no seats or a speed under swimming speed.
  **Done** (the fabric PR, `fabric/gameplay/vehicles.js`, `tools/check_vehicles.js`): the `Raft` (thornwood
  and duskfiber, carpentry bench at Novice, recipe `RecipeRaft`, unlocked by `TechBasicCarpentry`) and the `Boat`
  (thornwood planks and ferrite nails, recipe `RecipeBoat`, unlocked by the new `TechBoatbuilding`, which needs
  Basic Carpentry and Basic Smithing and has a book, `BookTechBoatbuilding`), plus `FerriteNails` from
  `RecipeFerriteNails` at the forge (unlocked by `TechBasicSmithing`). The `Vehicles` table gives swimming
  2.7 m/s (player base speed times 0.6), the raft 3.6 m/s, 2 seats, 200 durability, 0.3 m draft, and the boat
  6.0 m/s, 4 seats, 800 durability, 0.8 m draft; boarding reach 4 m, structure ownership, mount input, shallow
  ground stops, picking up returns the item. The validator rejects a vehicle with seats outside 1 to 8, a speed
  not above swimming or over 15 m/s, a draft outside (0, 3] m, a non-positive durability, an unknown tier, item,
  recipe or technology, a recipe that does not output the item, a technology that does not unlock it, two
  vehicles sharing an item, a vehicle item with no row, a policy other than the runtime's, and a refusal or label
  that is not a locale key or is missing. The `vehicle.*` label and refusal rows are already in `locale/ui.csv`
  (en and pt_BR), and the item, tech and book names are in `locale/content.csv`. CI runs the check.
  The tier is checked against the recipe's highest skill guard and the durability against the item; heading
  is persisted. The raft, boat and nails have their own shape archetypes (`raft`, `boat`, `nails`) in `tools/gen_item_assets.py`.
- **Runtime:** a vehicle is a world entity placed on water deeper than its draft, owned by the
  player who placed it (structure ownership rules, Phase 205). Mounting reuses the mount flow
  (Phase 216): interact to board, the vehicle moves with the rider's input, dismount on shore. A
  second seat carries a passenger.
- **Authority:** the host moves the vehicle, rate-limits and validates input like a mount, refuses
  boarding from out of reach, and beaches it (stops it) on ground shallower than its draft. A
  client never reports the vehicle's position.
- **Persistence:** a placed vehicle and its durability are saved with the world; picking it up
  returns the item.
  **Done** (the runtime PR): `src/world/vehicle_rules.gd` (reads the `Vehicles` table, water depth),
  `src/world/vehicle_slice.gd` (host-authoritative vehicles: place, board, seats, drive, beach, pick up,
  save data), `src/world/vehicle_wiring.gd` (bus, packets, tick, speed caps, save/load) and
  `src/player/vehicle_input.gd` (a hotbar vehicle item is placed with a left click; E boards or gets off,
  Shift+E picks up). The host drives a vehicle toward its driver's host-known position at no more than the
  fabric water speed and refuses any step onto water shallower than the draft, so it beaches at the shore;
  a rider further than the boarding reach from their seat (walking off on the shore) is taken off. The
  rider's speed cap aboard is the vehicle's speed × 1.25; no client packet carries a vehicle position (a
  forged `vehicle_moved` falls through `_route_c2h`). Vehicles are saved under the world's `"vehicles"` key
  (no format bump: a missing key is no vehicles) with position, heading, durability and owner; picking up
  returns the item with its durability. Positions are WorldPos records (exact far from the origin). Only the
  owner or their clan boards; when the driver leaves, the next rider takes the helm; a downed rider is taken
  off; a rider cannot mount a creature while aboard (`mount.refused.aboard`); the vehicle speed cap holds only
  over water. A packed vehicle weighs nothing in the pack (its hull carries it), so the 120 kg boat can be
  crafted and picked up. Tests: `vehicle_tests.gd`, `vehicle_net_tests.gd`; harness step `vehicle_crossing`
  (the client crafts the raft at a bench, places, boards and crosses a fixture lake the host lays beside the
  rendezvous, since the harness world has no pinned lake there; both peers report the same final position to
  0.1 m, and a forged mid-crossing `vehicle_moved` never makes the host's raft jump). Not built: sinking at
  durability 0, repair, a placement ghost.
- Labels and refusal reasons (`vehicle.refuse.too_shallow`, `vehicle.refuse.full`, …) are `I18n.t()` keys in `en` and
  `pt_BR`.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; the new check is in CI.
- A suite test places a raft on a lake, boards it, drives it across and asserts it moves at the
  fabric speed and stops at the shore; placing it on dry land or in water shallower than its draft is
  refused.
- A suite test: a passenger boards the second seat and moves with the boat; a third player is
  refused with `vehicle.refuse.full`.
- A suite test saves and reloads a world with a placed boat and finds it at the same position with
  the same durability; picking it up returns the item.
- A suite test asserts every vehicle label and refusal key exists in both `en` and `pt_BR`.
- A net harness step: a client crafts and places a raft, boards and crosses a lake; the host's
  position for it matches the client's within one tick, and a forged position update is ignored.
