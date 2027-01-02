# Roadmap history — Phase 402

## Phase 402 — See the wall before you build it: a building ghost, wall pieces and a shelter step that can be finished

Owner's playtest, 2026-12-29: the tutorial's shelter step (`build_shelter`, shown as "Step 34") could not be finished. The
card does not say how to build a wall, and nothing shows where a block will land. The owner wants to see a wall's shadow
before placing it, as with benches.

What the code does today:

- One middle click places one slab of 0.5 × 0.5 × 0.125 m (`VoxelEdit.place_block`, `VoxelConsts`). A wall 2 m wide and
  2 m high is 64 clicks, and each slab of wood costs one log.
- Nothing is drawn before the click. Stations have a tinted ghost (`StationPlacer`, `StationSlice.show_preview`, Phase
  268) and go down with a left click; blocks have no ghost and go down with a middle click.
- `place_block` returns false with no message when no block is selected, when the pack holds too few, when the cell is
  already solid, above the build ceiling and in a closed site. The player presses and nothing happens.
- Building needs three things the card leaves out: the hammer held in the hand, a block selected in the bottom bar, and a
  block that can be built with. Logs can; planks cannot (they are an item, not a material), although the planks card says
  "Planks build almost everything".
- The step's rule (`ShelterRule`, `BedSpawn.rules.shelter`) is never shown: a roof over the bed's own tile at most 3 m up,
  and 3 of the 4 sides solid 1 m above the bed's floor within 2 m of it.

**Built (2026-12-31).**

- **The table** (`fabric/gameplay/build_pieces.js`, `tools/check_build_pieces.js`): `block`, `wall`, `doorway`, `floor`, `roof`, at most
  128 cells a piece, one request each 150 ms.
- **The geometry** (`src/terrain/build_pieces.gd`, pure): the cells of a piece at an anchor (a tile and a slab height) turned a
  quarter at a time, and where the aim snaps it. A wall stands with a level top, fills down at most 1 m to the ground
  under each column, and lines its top up with the wall beside it, so one roof lies on both.
- **One answer** (`src/terrain/build_placement.gd`): `place_refusal` decides for the ghost, the host and a client's prediction. The five
  silent refusals have reasons now. A piece is planned cell by cell on an overlay (`StructureSlice.plan_piece`), so a
  roof can hang from its own cells, and is placed and paid for only when every cell passed.
- **The wire:** `block_piece_requested` carries the piece, the rotation and the anchor. The host builds with the block its own record
  says the player selected. The cells go out as one `piece` edit, bounded and checked on receipt. `EditPrediction` shows a piece at
  once and takes it out whole when refused.
- **The ghost** (`src/player/build_placer.gd`): the outside of the cells, green or red, with the piece, its keys (N and R), its cost, what the
  pack holds and the reason in the HUD line. Left or middle click builds with a hammer in the hand.
- **The hand:** a block box leaves the worn main hand in the hand (a hammer builds, an axe chops). With none worn, the block is held as before.
- **Cost:** a log is eight slabs (0.25 m³). Three walls and a roof are 256 slabs, 32 logs. Skill XP stays per slab.
- **The tutorial:** `hold_hammer`, `select_block`, `place_wall`, `build_shelter`, with the trigger kinds `tool_held`, `block_selected` and
  `piece_placed`. The card counts the walls and the roof from `ShelterRule.checklist`, and `ShelterGuide` marks the bed and outlines what is
  still open. A finished shelter passes the new steps.
- **Gates:** `build_piece_tests.gd`, `build_ghost_tests.gd`, the harness step `wall_placed_synced` (host, client and a second player), and the shelter
  chapter in the bot's `tutorial` step (`playtest_shelter.gd`, with `tutorial_wall_ghost.png` and `tutorial_shelter.png`).
- **Known limit:** a client does not hold the structure index, so its ghost cannot know a private owner's block or a limit of the
  material; it shows green, and the host's refusal takes the piece out again with the reason.
- **Left to people:** whether the shelter step is now clear to a new player.

## Tasks

**The ghost**
- `src/player/build_placer.gd`, the sibling of `StationPlacer`: while a block is selected in the bottom bar and a hammer is
  in the hand, a translucent shape shows exactly the cells the click would fill, every frame, tinted as the station ghost is
  (placeable or refused), with the reason in the HUD line. With a block selected and no hammer in the hand, the ghost shows
  as refused with the hammer reason. It hides under a menu and on the loading freeze.
- One pure `place_refusal` gives the answer, split out of `place_block`, which calls it itself, so the ghost and the host
  cannot disagree about a rule. It covers the selected block, closed site, newcomer ground, structure plan, hammer, material
  count, solid-cell and build-ceiling checks. The cells come from the same `_resolve_edit_tile` and `_place_span`. Every
  refusal has a reason key, including the five that are silent today.
- Left click places while the ghost is shown and a hammer is in the hand, as with stations. Without a hammer it keeps
  attacking, chopping and picking up, although the refused ghost shows: a block left selected must not disarm an axe or a
  sword. Middle click keeps working. Shift + left click still mines.

**Pieces**
- A fabric table `BuildPieces` (`fabric/gameplay/build_pieces.js`, with a validator and `tools/check_build_pieces.js` in CI):
  `block` (today's slab), `wall` (2 m wide, 2.5 m high, one tile thick), `doorway` (a wall with an opening a player fits
  through), `floor` and `roof` (2 × 2 m, one slab thick). A cap bounds the cells of any piece.
- With a hammer in the hand and a block selected, the shovel-mode key (`ShovelMode.KEY`) changes the piece and R turns it;
  the HUD line names the piece, both keys and what it costs against what the pack holds. The bottom bar selects the
  material, so R no longer has to cycle it here. `controls.*` rows follow.
- A wall snaps to the ground or to the wall or floor aimed at, and fills down to uneven ground (within the cap), so it leaves
  no gap. A roof snaps to the top of the wall aimed at.
- The intent carries a piece id, an anchor and a rotation, never a list of cells. The host works the cells out, checks reach
  and rate, runs every cell through the structure rules (`plan_place`) and the cost, and places all or nothing: a refused
  piece spends nothing and leaves no cell. A client predicts the piece and rolls it back whole on a refusal.

**Cost**
- One log stands for several slabs, through the fabric unit volume that Phase 370 gave to soil (its validator admits only
  natural ground today, so it is extended to wood), so that three walls and a roof cost at most 40 logs. Mining, dismantling and
  repairing use the same unit volume: building and taking down never returns more than was paid.

**The tutorial**
- `build_shelter` becomes steps that each say one thing and complete on their own: `hold_hammer` (hold it), `select_block`
  (put logs in the bottom bar and select them), `place_wall` (the first wall), `build_shelter` (close three sides and roof
  the bed). New trigger kinds go in `TRIGGER_KINDS`, `TutorialRules` and, where a player's state can show them, the facts.
- The `build_shelter` card shows a live checklist read from `ShelterRule`: `Walls 2/3`, `Roof: missing`. A marker in the
  world stands over the bed, and the sides that are still open are outlined around it.
- The card says what counts: which way a wall must stand, how close, and that a doorway side may stay open. The planks card
  stops claiming that planks build almost everything. All text in `en` and `pt_BR`, keys named by the player's own bindings.
- A player with `build_shelter` done keeps it, and the new steps before it pass silently. A player who had it open sees the
  new steps first (only done and dismissed steps are saved), and those their state already meets pass silently.

**Acceptance criteria**

- `npm run validate` and `npm run check-drift` pass; `node tools/check_build_pieces.js` and `node tools/check_tutorial.js`
  pass in CI and reject bad tables (no cells, over the cap, a doorway too small for the player).
- Suite: for each piece and rotation, the ghost's cells equal the cells the host fills, on flat ground, on a slope, against a
  wall and across a chunk border.
- Suite: each refusal gives a reason key present in both locales, the same from the ghost and from the host, and spends
  nothing; no refused placement is silent.
- Suite: with a block selected and no hammer in the hand, a left click still attacks, chops and picks up, and places nothing.
- Suite: a piece whose last cell is refused places no cell; an unknown piece id, a rotation out of range, an anchor out of
  reach and an over-rate intent are refused by the host.
- Suite: three walls and a roof built from the pieces round a bed satisfy `ShelterRule`, cost at most 40 logs, and return no
  more than they cost when dismantled at the top Building level.
- Suite: the checklist equals `ShelterRule` for no walls, one, two and three walls, and with and without a roof.
- Playtest bot: the `tutorial` step finishes the shelter chapter with the player's own inputs (select, turn, click), and takes
  a screenshot with a wall ghost on screen.
- Net harness: a client places a wall; the host and a second client hold the same cells; a refused wall is rolled back.
- The headless suite is green on both boot paths.
- Whether the step is now clear to a new player is a human check, filed as an issue when the phase lands.
