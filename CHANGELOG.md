# Changelog

Every release of Project Nihon, newest first. The version is `application/config/version` in
`project.godot`; CI fails when that version has no `## v<version>` entry here
(`tools/check_changelog.sh`). The release checklist is in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#releasing).
Phase numbers point at [docs/roadmap/](docs/roadmap/README.md) and [docs/roadmap-history/](docs/roadmap-history/README.md).

## Unreleased

**A character drawn like the classics (Phase 405).** The player's character has a new body and face, twelve new
hair styles, light in steps with a coloured outline (Options, Graphics, "Outlined characters"), a low stance and a guard
it raises in a fight. The colours of skin and eyes and one of six eye styles are chosen at creation. With nothing equipped it has a white shirt and
shorts on; a Novice Tunic dresses it in full, and worn helmets, capes, chestplates and shields now show on it.

**Bodies that move like bodies (Phase 406).** Every animation of the character and the creatures is redone: felling, mining,
digging, swings, being hit, falling and dying have a wind-up, weight and a follow-through. Jumping has its own pose, a runner
lands in stride, and a blow throws the body it hits away from the one who struck it. Moves flow into each other instead of
snapping, and creatures stand ready between bites and lean with the ground.

**Feet that stay put.** The feet of a character or creature no longer skate over the ground as it walks or runs: each body
takes strides of its own length, and short legs reach farther and leave the ground between two steps.

**A chest in the tutorial (Phase 404).** After the forge the tutorial has the player make a chest, place it and put
something in it. A player who already has one is not asked again, and the next steps do not wait for it.

**Dropped items look like what they are (Phase 403).** An item on the ground is drawn as itself, lying on the ground with a
soft ring under it that shows at night and in tall grass. E picks up the one you look at, and the prompt names it and says
how many there are.

**See the wall before you build it (Phase 402).** With a block selected, a see-through shape shows where it will go: green when it can,
red with the reason when it cannot. With a hammer in hand, N changes the piece (a slab, a wall, a doorway, a floor, a roof), R turns
it and a click builds it whole. One log is now eight slabs, so a first shelter takes 32 logs instead of 256. The tutorial leads to that
shelter in four short steps, counts the walls and the roof, and outlines the sides of the bed that are still open. Choosing a block
in the bottom bar no longer takes the tool or weapon out of your hand.

**No macOS build.** Releases ship Linux and Windows only.

## v0.4.0

The fifth and sixth playtest sets (Phases 304–318), plus boats, roads, fishing and a terrain sweep.
**Play both sides on v0.4.0:** a v0.4.0 host refuses a v0.3.0 client and the reverse, naming both versions.

**The hand holds the work (Phases 309, 314–317).** The selected hotbar item is the hand on both sides,
and work reads the held item only; tools go in the hand slot named by their equipment category. The
hotbar shows durability, and a right click opens an item's details. E interacts with the world and shows
what it will touch (Phase 311). The crafting window opens with Alt+C, and a focused window owns the input.

**A fight you can read (Phases 312–313, 321).** A creature shows its health and the damage dealt and
taken, and the creature you aim at shows its health bar. Each skill has one icon on a skill wheel, with
details on right click.

**Boats, roads and fishing (Phases 234, 235, 322).** Rafts and boats are placed, boarded and sailed.
Roads speed travel on foot and on a mount. A rod cast into open water brings a catch; the host refuses
anglers who are downed, aboard or mounted.

**The ground (Phases 247, 303, 306, 318–319).** Grass and bushes grow by biome, culled by distance.
Boulders and rocky mountains bring rock that only a pick takes. Far ground looks like near ground. Loose
items come from per-biome tables, branches lie near trees, and a regrown item takes a new spot. A cleanup
sweep tidied ground cover, the planet bake, the drawn ground and the chunk cache.

**Arriving in the world (Phases 304, 307–308).** The camera never goes into the ground, a new world starts
in the morning, and creatures are there when the player arrives, with a safe first spawn.

**Community (Phase 258).** A public wiki site and community channels.

**Fixes.** The native chunk builder no longer crashes on a short neighbour heightmap or in a coarse build,
and reads shared arrays as const. Vehicle riders are recorded exactly, with a smooth heading. Main-thread
costs from the drawn ground and ground cover planning are off the frame. The production art pin is the
assets repo's newest `main`, with the first production sounds (A50).

## v0.3.0

The round after the owner's playtest with a second player on 2026-11-20 (Phases 291–296 filed), plus
equipment by trait, several characters per player, finding servers, the planet bake and shaping the ground.
**Play both sides on v0.3.0:** joins now carry the game version and a v0.3.0 host refuses a client of
another build, naming both versions. A v0.2.0 host has no such check, and a v0.3.0 client joining one is
untested.

**Playing with someone else (Phases 291–294).** Other players are drawn as people, wearing their body,
hair and the item in their hand, and they and the creatures walk and run between states instead of
jumping. A right-click look puts the pointer back where it was. The market names the seller and the
author of a proposal.

**Equipment, not tools (Phases 229, 295–296).** Every held item is equipment of a category, and what it
can do (fell, mine, dig, build, pick a lock, fight) follows from its traits. Skills are capped by the
tier of the gear: bare hands and a missing tool are novice, and each working material raises the ceiling.

**A body that does the work (Phases 280–281, 284, 286–287).** The selected hotbar item is in the hand.
Chopping, mining, digging, building and dissecting play their own clips, with a strike beat that cracks
the mark, shakes a tree and throws chips. Fighting chains into combos whose hit lands at the clip's
impact time, re-checked then, with hit reactions and knock-back. Hair sits on the scalp by its anchor,
and men and women have their own bodies and heads.

**Several characters per player (Phase 226).** A player keeps up to four characters on a server, each made
from scratch from the main menu; the account is who connects, the character is who plays. An older save's
player becomes that player's first character.

**Finding servers (Phases 297–298).** Hosts listen on IPv4 and IPv6, answer a status port and are found
on the LAN. A `--registry` role keeps a public server list, which the Join screen shows; a host opts in
with `--public` or "Show in server list".

**The planet and its water (Phases 232, 245, 302).** New worlds are shaped by a planet bake: priority
flood, flow and rivers, hydraulic erosion and a biome per cell, with a native twin. Rivers have soft
banks, lakes have shores and levees and keep off the spawn plain, and water at a chunk's frontier eases
into the older ground. A world keeps the bake of the worldgen version it was made with.

**Shaping the ground (Phases 300–301, 303).** A dig is a brush by volume, with yield and work time
by the volume removed. A shovel also fills, flattens and smooths, paid from the soil carried. Boulders and
rocky mountains bring rock that only a pick takes.

**Fixes.** A stalled link's backlog no longer plays back as a burst of fast steps. Ground on bedrock beside a
dug-out column walls down to bedrock, and coarse distant cells under bedrock keep a floor (#612, #614). The
ground shader guards its divisions and blend floors against the black spots seen in playtest (Phase 285). A host boot no longer fires a stray combat round. Tree models that
fail to load are retried. The split source files are named for what they hold (Phase 257). The
production art pin is the assets repo's newest `main`.
A dig shows in the frame it completes again on a slow machine, even while the ground round it is still
streaming in, and a dug chunk's soil shading costs less to build.

## v0.2.0

The first round after the owner's playtest of 2026-11-19 (Phases 278–290 filed), plus the network,
terrain-cache and stress work that followed v0.1.0. **A v0.2.0 client cannot join a v0.1.0 host or the
reverse:** the hot packets moved to a binary wire format.

**Work that feels like work (Phases 279, 288–290).** Picking up moved to E (the equipment window to T),
both rebindable input actions read by the controls legend and the tutorial cards. Holding to chop, dig or
mine shows a bar under the crosshair that says to keep holding, with a hint after an early release. The
stone shovel digs soil twice as fast, a held dig chains into the next block so a trench is one dig, and
the tutorial marks the nearest ferrite under shallow soil with a beacon. Crafting recipes are cards with
a real icon, the window opens wholly on screen and its columns follow its width.

**A world that looks less like boxes (Phases 278, 282–283).** Trees draw from a model per species with a
tapered trunk, a closed crown that sways (`nihon/graphics/tree_sway` turns it off) and faces wound the
right way round; a felled tree topples away from the feller, then sinks and fades. Loose stones and
branches draw with their own models, varied in turn, size and shape.

**Flight that handles like flight (Phase 237).** Inertia, steering by the camera, and a view that lags
and widens with speed.

**Faster revisits and lighter packets (Phases 244, 256).** Built chunk meshes (client) and generated
heightmaps (host) are cached on disk, keyed by world seed, generator, mesher and edits, so land seen
before loads from disk on a worker. Player states and snapshot chunks travel in a fixed binary layout,
compressed when large.

**Measuring the server (Phase 250).** The stress run can put its bots on another machine over a
token-checked control channel, and `docs/perf/server-ceiling.md` records the loopback numbers.

**Fixes.** A remote client's melee swing now reaches the host, which checks range, rate and target before
it lands. A refused pick-up says why. Sounds cap their polyphony. The tutorial marker searches again after
a teleport or respawn. The production art pin is the newest, and a release tag now must pin the assets
repo's newest `main` (`tools/check_assets_pin.sh`).

## v0.1.0

The first public build: everything from Phase 1 to Phase 255. The downloads carry the public
placeholder art only (grey boxes, simple shapes and CC0 textures), because the production art lives in a
private submodule. The game is complete without it, but it does not look finished.

**The design bible as a fabric (Phases 1–42).** Materials, creatures, skills, items and world systems
are declared once in a [Newel](https://github.com/Tubaleviao/newel) fabric and generated into the
bible, the wiki and the Godot resources the game reads, with a drift check in CI so the three never
disagree.

**A deterministic planet (Phases 43–98, 187–191, 211, 217).** An Earth-sized voxel world built from a
seed: climate, biomes, ores, peaks to about 8,850 m, static lakes and rivers, exact positions far from
the origin, and a stable-world rule so land that was recorded never changes under a newer generator.
Chunks build on worker threads, and the near ring keeps up with flight at 270 m/s.

**Multiplayer with a host that owns the truth (Phases 99–172, 194–196, 218).** A listen host or a
dedicated server runs the world and clients apply what it syncs. Network input is validated,
rate-limited and scoped per peer; chat and admin commands are host-authoritative; the world, the
players and their packs persist per region.

**Living in the world (Phases 99–172).** Gathering, crafting at stations, building with blocks, combat,
taming, creatures with bodies, a day and weather cycle, fast travel between waystones, and the whole
UI in English and Brazilian Portuguese (Phase 131).

**An RPG's face (Phases 173–186).** Item and window icons, attributes, a character sheet with a paper
doll, character creation, admin tools, and a guided first hour that teaches moving, gathering, the
first tools and stations, a shelter with a bed and a first hunt.

**Clans and buildings that stand up (Phases 197–216).** Clans with invites and every member's skills in
view, owned private or clan buildings with durability, dismantling and destruction, a circle round each
building where no creature spawns, skills that grow from work, chests and doors with locks, books and
blueprints, clan tiers, floor limits by material up to 163 floors, chibi body sheets and mounts.

**The front door (Phases 219–224).** Text fields that own the keyboard, Space-only jumping, re-creating
a character, a main menu with local worlds and a Join page, and an Esc menu.

**Terrain that looks right (Phases 240–243, 248–249).** Smooth natural ground from a surface-nets
mesher with a native port, terrain materials blended by a triplanar shader, level-of-detail rings out
to the horizon, and a native library built for release on Linux, Windows and macOS.

**A repository others can use (Phases 252–255).** An open-source licence and a contributor's guide,
flaky gates demoted to report-only with a gate-health check, `.uid` sidecars tracked, the version in a
corner of the main menu, this changelog, and a release workflow that plays the bot's `create`, `walk`
and `mine` steps on the Linux export before it publishes anything.
