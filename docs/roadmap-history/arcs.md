# Roadmap arcs

The introductions of the arcs that were in `ROADMAP.md` when Phase 401 replaced it with the board and one file per
phase. Kept for the reasons they record. Order and status live on the board, not here.

## Next: playtest fixes and the game's front door (Phases 219–226)

Filed by the owner on 2026-11-06 after playing `main`. Four are bugs found in play (typing in the
chat box, Enter jumping, re-creating a character, an overfull character window). Three give the game
what every game has and this one does not: a main menu, a pause menu on Esc and an options window.
The last lets a player keep several characters and pick one from the main menu. The bugs come first,
because the menus reuse the keyboard routing Phase 219 fixes.

| Phase | Title |
|---|---|
| 219 | A focused text field owns the keyboard: no reversed text, no movement, jumps or hotkeys while typing |
| 220 | Enter never jumps: a `jump` action on Space only |
| 221 | Re-creating a character from the Character window |
| 222 | The Character window fits: fewer rows, the friend code moves to the map |
| 223 | A main menu: play a local world or join a server |
| 224 | The Esc menu: resume, options, exit to main menu, quit |
| 225 | The options window: sound, graphics and game settings |
| 226 | Several characters per player: a new one starts from scratch, chosen in the main menu |

## Arc: one character across worlds (Phases 227–231)

Parked on 2026-11-10 except Phase 229. Phases 227, 228 and 230 were un-parked on 2026-12-11; 231 stays parked. The design below stands for when the
rest of the arc is picked up again.

Decided by the owner on 2026-11-07. A player can take a character into a friend's world, level up
there, and keep that progress in their own world. Enshrouded does this by trusting a character file
held by the client. That breaks this game's trust rule (the host never trusts client-reported
state), and it would let one world flood another's economy. So only the character's **knowledge**
moves between worlds, and only as **evidence the host can verify**:

- **Travels:** the player's identity (a keypair), name, appearance, skill XP and cosmetics.
- **Stays in the world:** inventory, equipment, research (technology is per player, but it is
  discovered again in each world, never ported), books learned, position, spawn bed, clan
  membership and owned structures.
- **Skills are capped by the gear:** a combat skill's advanced abilities need a weapon of the same
  tier, and a crafting skill's advanced recipes need a tool and a crafting station of the same tier.
  Weapons, tools and stations are all made in the world. A ported master swordsman still has to
  research, gather and forge a master-tier blade in the new world first, and a ported master smith
  has to build a master-tier forge and hammer before making master-tier goods, so the new world's
  early game stays intact.
- **Cosmetics** are bound to the player's key. They travel to every world because they do nothing
  to the economy, and they can never be traded, dropped, gifted or worn by another player.
- No trophy items for now.

The arc starts after Phase 226, because the keypair identifies the player (the account) and Phase
226 separates player from character.

| Phase | Title |
|---|---|
| 227 | Identity and portability in the fabric: keypair identity, the key algorithm, what travels, bound cosmetics (gear-gated skills went to 229) |
| 228 | Keypair identity at runtime: a challenge-response join replaces the cached player id |
| 229 | Skills capped by the gear: advanced abilities need a weapon of their tier, advanced recipes a tool and station of theirs |
| 230 | Characters across worlds: signed progress, an import policy per world |
| 231 | Cosmetics bound to the key: they travel and cannot be shared |

Parked by the owner on 2026-11-10, except Phase 229, which stands on its own (see the priority order). Phases 227,
228 and 230 were un-parked by the owner on 2026-12-11; their specs sit around Phase 299.

## Next: water, travel and the barber (Phases 232–236)

Filed by autopilot on 2026-11-10 from the Deferred list and the open review follow-ups. Phase 232
finishes the review notes on Phase 217's lakes and rivers (#573) and the mount follow-ups (#593).
Phase 233 makes water flow where players dig. Phases 234 and 235 are the boats and roads the
deferred fast-travel item names. Phase 236 is the hair and dye screen the owner deferred on
2026-11-06. Their order is now set by the priority order.

| Phase | Title |
|---|---|
| 232 | Water that holds up: lake shores, the river seam and mounts at fords |
| 233 | Flowing water: a bounded cellular automaton on edited chunks |
| 234 | Boats: crossing lakes, rivers and the sea |
| 235 | Roads: built paths that speed travel on foot and on a mount |
| 236 | Changing hair style and colour: scissors and dye, at a Stylist Bench |

Phases 233 and 236 were parked by the owner on 2026-11-10; 236 was un-parked on 2026-12-17.

## Arc: terrain that looks, flies and streams well (Phases 237–247)

Filed by the owner on 2026-11-10 after comparing flight and terrain with Enshrouded. Three problems:

- **Flight is clumsy.** `/fly` is the walking controller with gravity off. Velocity follows the keys
  with no inertia, the look direction does not steer, and the capsule's step-up, dive guard and
  buried-lift rescue snap the body near the ground.
- **Streaming costs too much.** The voxel window is 9×9 chunks of 32 m (Phase 42), coarse inside it
  past the reach ring (Phase 190). Past the window there is nothing between it and the shape-only
  distant ring (Phases 51, 164, 165), so a flyer outruns the window and every crossing rebuilds. The
  build workers take every core but one, and no release export is ever measured: CI and the
  playtest run the editor binary with the `template_debug` native library.
- **The ground looks blocky.** Natural ground is meshed as stepped columns with vertex colour. There
  are no terrain textures.

Decided by the owner on 2026-11-10:

- **One world seed** for every world, in the fabric. Worlds differ by their players and edits, not by
  their terrain.
- **A small planet with one continent** (revised the same day; first decided as a quarter of Earth):
  the equator becomes 2,000 km, and one continent is open at launch. The others are reserved by the
  seed and opened later as fabric data, so the world can grow with its players.
- **Smooth natural ground** with blended, triplanar-textured materials. Placed blocks stay blocky.
- **Bake what a seed decides, in two layers.** The whole planet at 2 km cells (continents, rivers
  with flow, erosion, biomes), and 2 m erosion detail in 4 km regions, baked on demand around
  players and kept on disk. A full planet at 2 m would be about 2.5 TB, so it is never baked whole.
  The regional bake (Phase 246) is parked; the planet bake (Phase 245) stays.
- **CC0 terrain textures** (ambientCG / Poly Haven) to start, replaceable by production art later.

The order is set by the [priority order](order-notes.md): the native base (248) and the world's size
and seed (238) first, then streaming (239), the godot_voxel review (249), the look (240–242), level of
detail and caching (243–244), and later flight (237), the planet bake (245) and ground cover (247).

| Phase | Title |
|---|---|
| 237 | Flight that handles like flight: inertia, steering by the camera, no ground-walking fixes in the air |
| 238 | One world: a fixed seed, a 2,000 km planet and one continent |
| 239 | Streaming that keeps up: a speed-scaled lead, adaptive workers, an attach budget |
| 240 | Smooth natural ground: a surface-nets mesher (GDScript reference) |
| 241 | The native smooth mesher, and coarse chunks built smooth |
| 242 | Terrain materials: blend weights, a triplanar shader and CC0 textures |
| 243 | Level of detail past the window: voxel rings out to the distant ring, faded, under the haze |
| 244 | A chunk cache on disk: the host keeps generated chunks, the client keeps built meshes |
| 245 | The planet bake: continents, rivers with flow, erosion and biomes at 2 km |
| 246 | The regional bake: 2 m erosion detail in 4 km regions, on demand around players |
| 247 | Ground cover: grass and bushes by biome, culled by distance |
| 302 | The planet bake, part 2: hydraulic erosion, biomes, macro height from the bake and the host's copy |

## Arc: digging worth doing (Phases 300–301, 303)

Filed by the owner on 2026-11-25 after reviewing [GDVoxelTerrain](https://github.com/JorisAR/GDVoxelTerrain)
(MIT, Joris AR), a Godot smooth-voxel plugin whose edits are SDF brushes: a dig or a build is one small
op (shape, position, radius, boolean or smooth boolean) applied to the field and re-meshed, with the
edit's material painted onto what it touched. Digging here is the opposite: one mine removes one
0.5 × 0.5 × 0.125 m slab (0.03 m³) from one column, a 1 m cube is 32 holds, and on the smooth
mesher (Phase 240) a slab barely shows. The review kept the brush ops, the smooth boolean maths
(`sdf_operations.h`), paint-on-edit and the populator's placement filters (into 247); it left the
octree storage, since the run columns, op logs and stable-world rule already work and the brush can be
rasterised into them.

## Next: foundations, the server's ceiling and a human playtest (Phases 248–251)

Filed by the owner on 2026-11-10 with the priority order. Phase 248 splits the release build out of
Phase 239 and gives every later native port (241, 245, and whatever 249 adopts) one shared base.
Phase 249 checks what Zylann's voxel engine already solves before Phases 240–244 build it. Phase 250
measures how many players one server holds on real hardware. Phase 251 is the owner playing the game.

| Phase | Title |
|---|---|
| 248 | The native library base and a release build |
| 249 | What to reuse from Zylann's godot_voxel: a review, then the parts that fit |
| 250 | The server's ceiling: one machine serving, another running the bots |
| 251 | A human playtest: what would make the game fun |

## Next: a licence, a green `main` and a first release (Phases 252–258)

Filed on 2026-11-12 from a read-only review of the repository (its findings, ranked by impact, are
the order of this table). The repository is public and says "open-source" but has no licence file,
so legally nobody may fork, build on or redistribute it. `main` was red in 18 of its last 40 CI
runs: 7 of the last 8 failures were the playtest bot's gait assertion on the `walk` step ("left foot
ahead 100% of 36 frames, 0 lead switches"), a presentation check that fails the whole gate, and the
latest was the stress job finding a largest passing crowd of 0 for `cluster`, `cross` and `spread`
(baseline 16) and 16 for `pole` (baseline 32) on the merge of Phase 243 (#618). The release workflow
exists but no tag has ever been pushed, so no one but the owner has ever run a build. The working
tree carried an unignored `.claude/` folder of 600 MB, eight untracked `.uid` files, two lockfiles
and a submodule pointer rewound three commits. The 1,500-line cap on source files is met by nine
files named `*_part_1.gd`, `*_part_2.gd`, `*_part_3.gd`, split by line count rather than by what (renamed in Phase 257)
they do. The deployed wiki deferred since Phase 9 is still deferred, and the repository has no
`CONTRIBUTING.md` and no Discussions, although the constitution's `CommunityOwnsTheFuture` principle
says decisions are proposed publicly.

| Phase | Title |
|---|---|
| 252 | A licence and a contributor's front door |
| 253 | A green `main`: flaky gates demoted, the stress regression explained |
| 254 | Repository hygiene: `.uid` files tracked, one lockfile, nothing stray |
| 255 | The first release: `v0.1.0` from the release workflow |
| 256 | A binary wire format for the hot packets |
| 257 | Split files named by what they do |
| 258 | The public wiki and the community channels |

## Next: the first hour, from nothing (Phases 259–266)

Filed by the owner on 2026-11-13 from a Phase 251 playtest session, as top priority. A new character
is handed a tunic and a carpenter's axe (Phase 180, Phase 184) and spawns wherever the per-player
spawn search lands (Phase 53, `spawn_finder.gd`), among whatever creatures live there. Mining and
chopping are one click each with no wait (`voxel_edit.gd` `mine_block`, `tree_slice.gd`
`chop_tree`); a tree takes bare hands, slowly, and the first pick needs a carpentry bench
and a forge (the tutorial's `first_stations` and `first_tools` chapters). A dig reaches the screen
only after the host applies it and the chunk is re-meshed on a worker. Dropping from the inventory
drops one unit, or the whole stack with Shift (`ui_slice.gd` `finish_world_drop`). The world avatar
is the `models/player_rig.glb` rig (`attach_default_rig`), while the creation screen and the
Character window's doll are built by the older procedural body (`character_body_actions.gd`
`_make_visual`), which draws hair as one box tinted by the colour and ignores the chosen style; the
per-style hair meshes (`models/characters/hair/<id>.glb.raw`) are generated but never loaded.

The owner wants the game to start from nothing: bare hands, loose stones and branches, stone tools
made on the spot, then trees, rock and weak creatures in a large gentle area with enough of
everything for the whole tutorial.

| Phase | Title |
|---|---|
| 259 | Work takes time: bare hands, tools and a progress bar |
| 260 | Stone tools: an axe, a pick and a shovel from wood and stone, no bench |
| 261 | The newcomer grounds: a large, gentle spawn area with loose stones and branches |
| 262 | Starting with nothing, and a tutorial that begins from bare hands |
| 263 | Digging that shows at once: a predicted edit and a priority remesh |
| 264 | Dropping part of a stack: a quantity slider |
| 265 | One body everywhere: the creation screen, the Character window and the world draw the same avatar |
| 266 | A chibi character worth looking at: the art direction and the player rig |

## Next: stations you make, and windows a player can read (Phases 267–274)

Filed by the owner on 2026-11-14 from a Phase 251 playtest session. Every station is placed from
the start with B (cycle), N (ghost) and V (place); only waystones, beds, chests, doors and the
hearth cost an item. The crafting window lists every recipe, whatever station it needs, as text
rows that show entity ids ("RecipeAethermiteBow", "TechBasicSmithing") with no translation: fabric names were left to Newel's
catalog generator (the Deferred "Localized fabric content"), which Newel no longer plans. The
technology window is a list, not a tree. The skills window is a grid of buttons labelled by tier, so
every skill reads "novice", and nothing shows the professions skills lead to.

The owner wants stations crafted, carried in the hotbar and placed with a ghost; a hand crafting
window and one window per station; a technology tree with lines and zoom; a skill wheel with the
shared skills in the centre and the professions on the rim, each skill placed toward the professions
it belongs to and outward as it grows advanced and unique, with its own page and the player's focus;
professions that unlock titles the player chooses to wear; and gathering skills of their own
(Mining, Woodcutting, Foraging, Skinning) instead of gathering raising crafting skills. The game
has no classes (the constitution's "no hard class system"): professions stay earned from skill
tiers, several at once, and the UI calls them professions.

| Phase | Title |
|---|---|
| 267 | Names a player can read: localized names for items, recipes, technologies, skills and professions |
| 268 | Stations are made, carried and placed from the hotbar |
| 269 | Crafting by hand, and at the station |
| 270 | The technology tree: nodes, lines, zoom |
| 271 | The skill wheel: professions around the edge, shared skills in the centre |
| 272 | A skill's own page, and where the player's focus went |
| 273 | Titles: professions unlock them, the player chooses one |
| 274 | Gathering: Mining, Woodcutting, Foraging and Skinning are their own skills |

## Next: sound (Phases 275–)

Agreed with the owner on 2026-11-18. The game had no sound: no files, no playback code, and the options
window's Music and Effects buses were created at runtime because the project shipped no bus layout. The owner
wants a working audio pipeline before any sound art: sounds load from the `.raw` asset tree like every other
asset, every key has a public placeholder, gameplay plays events from a fabric table, and the private assets repo
gets audio style rules, a checker and a SuperCollider source pipeline (its Phases A38 and A39). Real sound art is
not part of the arc. Phase 275 is the contract (keys, layout, manifest section, play API) the rest builds on.

| Phase | Title |
|---|---|
| 275 | Audio foundation: a sound loader, an event table, a bus layout and placeholder sounds |
| 276 | First sounds wired in: clicks, windows, footsteps, the dig, pickups, a creature's attack, ambience and music |
| 277 | Sound gaps: other players' footsteps, rock underfoot on cliffs, music on the main menu |

## Next: the third playtest set (Phases 278–290)

Filed by the owner on 2026-11-19 after playing `main` (Phase 251), at high priority. What was found: rocks and
branches on the ground are the same grey box; picking up is on T; the item chosen in the hotbar is not in the
hand; chopping a tree plays no animation; a felled tree squashes into the ground and stays; the top of a tree
can be seen into; hair floats above the head; the grass shows black spots; male and female characters look the
same; fighting looks stiff; the crafting window's icon area is a thin strip; the work bar is drawn half off
screen in the top-left corner and the tutorial never says to hold; digging to rock with the shovel is slow;
mining, digging, building and dissecting have no animation of their own. Each phase names the private art it pairs with (`project-nihon-assets` Phases
A40–A46). The placeholder rule holds: each phase lands with public placeholders and is playable without the art.

| Phase | Title |
|---|---|
| 278 | Rocks and branches that look like rocks and branches |
| 279 | Pick up with E |
| 280 | The hotbar item in the hand |
| 281 | Work you can see: chopping, mining, digging, building and dissecting animations |
| 282 | A felled tree falls, then goes |
| 283 | Trees that look like trees: closed faces, a trunk and a real crown |
| 284 | Hair that sits on the head |
| 285 | Grass without black spots |
| 286 | Men and women who look different |
| 287 | Fighting that reads: combos, impact timing and hit reactions |
| 288 | Recipe cards you can read: a real icon area in the crafting window |
| 289 | Hold to work, told and shown: the work bar in view, and the tutorial says hold |
| 290 | Digging that does not drag: a faster shovel on the way to rock |

## Next: the fourth playtest set (Phases 291–296)

Filed by the owner on 2026-11-20 after playing `main` with a friend (Phase 251). What was found: another player is
geometric shapes with a name above them, not a person; other players and creatures move in jumps instead of
walking; every right click moves the mouse pointer up and to the left; the market shows the seller's id, not
their name. And a design decision: there are no tools that cannot be used in combat. Every held item is equipment
of a category (knife, sword, axe, hammer, pick…), and what it can do follows from its traits: Sharp with Blunt
(heavy) fells trees, Piercing with Blunt mines, any knife dissects; picks are the weakest weapons.

| Phase | Title |
|---|---|
| 291 | Right-click look puts the cursor back where it was |
| 292 | The market names the seller |
| 293 | Other players look like people |
| 294 | Other players and creatures walk instead of jumping |
| 295 | Equipment categories and traits replace tools (fabric) |
| 296 | Work and combat by trait: no more tools in the game |

## Next: the fifth playtest set (Phases 304–313)

Filed by the owner on 2026-11-29 after playing `main` (Phase 251), with screenshots. What was found: far grass shows
grey rock-like streaks that vanish as the player comes close; trees, branches and rocks float above the ground; after
digging a hole and stepping in, the camera goes under the ground; a fight shows neither the creature's HP nor whether
a hit did damage; a station opens with U instead of E, and nothing shows what is interactive; a new world starts at
night; creatures appear only after the player has walked around, out of nothing; an axe anywhere in the pack fells
trees at axe speed, and the selected hotbar item is not felt to be in the hand; durability is not in the hotbar and
right click in the inventory shows no details; the skill window shows the same skill several times. Placed after 247
in the priority order.

| Phase | Title |
|---|---|
| 304 | The camera never goes into the ground |
| 305 | Trees, branches and rocks sit on the ground they are drawn on |
| 306 | Far ground looks like near ground: no rock streaks from the level of detail |
| 307 | A new world starts in the morning |
| 308 | Creatures are there when the player arrives, and the first spawn is safe |
| 309 | The hotbar equips: the selected item is in the hand and the only one that works |
| 310 | Durability in the hotbar, and an item's details on right click |
| 311 | E interacts with the world, and an E shows what it will touch |
| 312 | A fight you can read: the creature's HP and the damage dealt and taken |
| 313 | One icon per skill: a unique skill wheel, details on right click |

## Next: the sixth playtest set (Phases 314–318)

Filed by the owner on 2026-12-06 after playing `main` (Phase 251). What was found: with an axe selected in the
hotbar, the tutorial's chop step still says the tree is cut with bare hands; with a pick selected, mining rock says
a pick is needed in the hand, and dragging the pick onto the hand slot of the Character window does nothing; the
crafting window opens with Alt+H instead of Alt+C; with a window open, Space still jumps, the wheel zooms the camera
and E interacts with the world, and Space does not craft; loose stones and branches come back at the same spots and
lie the same way in every biome, the desert included. The two hand bugs come first: they block the tutorial.

| Phase | Title |
|---|---|
| 314 | The selected hotbar item is the hand on both sides: chop and mine with the tool you hold |
| 315 | Tools go in the hand slot: dragging a pick or an axe onto the hand equips it |
| 316 | The crafting window opens with Alt+C |
| 317 | A focused window owns the input: no jumping, zooming or interacting behind it, and Space acts in it |
| 318 | Loose stones and branches by biome, at new spots each time |

## Next: who connects, kept private (Phase 323)

Filed by the owner on 2026-12-11 after a review of how players are identified. The account id a client presents
is a bearer secret and the game's traffic is not encrypted. Phase 323 encrypts the traffic; Phase 228
(keypair identity) later makes the id worthless to anyone who copies it.

| Phase | Title |
|---|---|
| 323 | Encrypted game traffic: ENet over DTLS, so a join cannot be read off the network |

## Next: the seventh playtest set (Phases 324–332)

Filed by the owner on 2026-12-12 after playing `main`. What was found: a boar hides underground and attacks from
there, so its attacks look like they come from nothing; mining ferrita under the white blocks that look like flowers
can end, after the full five-second dig, with "the host refused this edit" while the player is connected and no land
is claimed; the tutorial window is too big; the Game tab of the Esc options overflows the screen and shows the controls
below its buttons; windows are translucent, can be bigger than the game window and can stack; the grass reflects light
and looks like water; the Trade (Alt + Y) window sits in the windows pane; the technology window lists books with a
write button that names no station, and no station exists yet to write them at.

| Phase | Title |
|---|---|
| 324 | Creatures stand on the drawn ground: no body sinks below the surface it attacks from |
| 325 | A refused dig is refused before the dig: the host checks at the start, and the ferrita dig is fixed |
| 326 | The tutorial is a small panel under the map: title only until expanded |
| 327 | The Game options tab fits the screen, and the controls window opens from it |
| 328 | Windows are opaque, fit the game window, and only one is open at a time |
| 329 | Grass stops reflecting light like water |
| 330 | Right-click another player: a menu with Trade and Friend request |
| 331 | A trade is a request: the invited player keeps moving until accepting |
| 332 | Books move to a Writing Station |

## Next: friends, keys, farming and ruins (Phases 335–339)

Filed by autopilot on 2026-12-16, when every open phase was done, parked (236) or the owner's (251). 335 is a sweep of
the four terrain and loose-items review leftovers; 336 finishes Phase 330's friend requests with the list they lead to;
337 lets a player keep their Phase 228 key and closes #863; 338 and 339 come from the Deferred list (Farming, and WFC
ruins).

| Phase | Title |
|---|---|
| 335 | Terrain and loose items cleanup sweep: the chunk cache, the drawn ground and loose items |
| 336 | The friends list: kept across restarts, online at a glance, a whisper away |
| 337 | Keep your player key: back it up, restore it, and the legacy id only to its own host |
| 338 | Farming: tilled soil, seeds and a harvest |
| 339 | Ruins: small deterministic ruins found in the wild |

## Next: skills that can be earned, and things to eat (Phases 340–343)

Filed by autopilot on 2026-12-16. Every runtime XP grant goes through `WorkSkills.grant` from `fabric/gameplay/work.js`,
and 17 of the 29 skills have no row there: every combat skill, every exploration and social skill, the magic skills
and VoidSmithing. Some of those tiers gate things (Phase 229's abilities, guild formation, the broker fee), so the
gates can never open. 340 adds combat XP and an audit that lists every skill without a source; 342 and 343 add
sources for the exploration, social and Archery skills; 341 makes food and potions usable, which 338's crops expect
to exist. The magic skills, Tracking, Stealth, Speechcraft, Diplomacy and VoidSmithing stay in 340's
`SKILLS_WITHOUT_SOURCE` table, each with its reason, until systems exist for them.

| Phase | Title |
|---|---|
| 340 | Fighting teaches: combat skills earn XP, and every skill's XP source is audited |
| 341 | Eating, drinking and cooking: food and potions do something |
| 342 | Exploring, trading and leading earn XP: Navigation, Cartography, Trade and Leadership |
| 343 | Bows that shoot: arrows, a host-simulated flight and Archery XP |

## Next: playing at night, playing with any eyes and ears, and settling in (Phases 349–352)

Filed by autopilot on 2026-12-17, when every listed phase was done, claimed or already filed. Night is only darker
(nothing a player makes gives light); the options window has no interface scale, captions or colour-blind palette;
nothing written can be left in the world; and tame animals cannot be kept. No `autopilot-followup` cluster was large
enough for a sweep: the two open ones (#880, #882) and the other open issues are visual checks for a person or need
an owner's decision (#658's two options), so none is filed as a step.

| Phase | Title |
|---|---|
| 349 | Accessibility: interface scale, sound captions and colour-safe markers |
| 350 | Light in the dark: torches, campfires and lanterns |
| 351 | Signs: placed boards that carry a short text |
| 352 | Husbandry: tamed animals that stay, breed and give |

## Next: the eighth playtest set (Phases 353–362)

Filed by the owner on 2026-12-17 after playing `main`, at high priority. What was found: the controls window still
has the tutorial switch and the language button, which the Game options tab already has; loose stones and branches
are small and some float above the ground; tutorial steps that ask to open a window (the inventory among them) do
not say which key opens it; a selected axe is not seen in the character's hand, and chopping shows no strike on the
tree; stopping a chop halfway and starting again starts from zero; the technology window still lists books though
the Writing Station (Phase 332) now writes them; the "missing materials" notice of a research shows under the
window's title, far from the button, and "Requires" shows even when nothing is required; ferrita boulders are small,
and there are no plain stone boulders that look different from them; animals are met too often; and nothing shows
how long a research still needs.

| Phase | Title |
|---|---|
| 353 | The controls window lists controls only: no tutorial switch, no language button |
| 354 | Bigger loose stones and branches, lying on the ground |
| 355 | Every tutorial step that opens a window names its shortcut |
| 356 | The tool in the hand, and the hand that strikes |
| 357 | A resource keeps its work: a half-chopped tree stays half chopped |
| 358 | Books leave the technology window |
| 359 | Research feedback beside the button, and no empty Requires line |
| 360 | Bigger ferrita boulders, and stone boulders that look different |
| 361 | Fewer animals in the world |
| 362 | A progress bar for the research under way |

## Next: the ninth playtest set (Phases 365–367)

Filed by the owner on 2026-12-18: the chest window is not useful (an item is put in or taken out by typing its name
and a count); placed benches are coloured boxes; and selecting an empty hotbar box leaves the last item in the hand.

| Phase | Title |
|---|---|
| 365 | The chest window: the inventory beside it, items moved by drag and drop |
| 366 | Placed stations with a look of their own |
| 367 | An empty hotbar box is an empty hand |

## Next: the tenth playtest set (Phases 368–381)

Filed by the owner on 2026-12-21 after playing `main`: a pick on a stone boulder asks for a shovel; a stone-shovel dig
fills the pack with soil; the research bar is still missing; the forge looks ugly; the head is too big; creatures die
nose-down; a skinned carcass should show its bones; skinning should be on E; gathered items should show in the chat; a
tutorial step met early gets stuck; the Barber button belongs at the Stylist Bench, the respawn button in the game
options; the bed and benches should be on the world map; earned XP should show; and held tools look clumsy.

| Phase | Title |
|---|---|
| 368 | A pick mines a stone boulder |
| 369 | A tutorial step already done is skipped |
| 370 | A shovel digs a handful, not a cartload |
| 371 | E skins a carcass |
| 372 | Every gathered item shows in the chat |
| 373 | A small sign when experience is earned |
| 374 | Respawn moves to the game options |
| 375 | The Barber opens only at a Stylist Bench |
| 376 | Your bed and your benches on the world map |
| 377 | A dead creature lies on its side |
| 378 | A skinned carcass leaves its bones |
| 379 | A smaller head |
| 380 | A forge that looks like a forge |
| 381 | Tools and weapons held the way they are held |
