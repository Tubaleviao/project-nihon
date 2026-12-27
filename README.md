# Project Nihon

An open-source sandbox MMORPG where players build a civilization. The world is persistent, expands over time, and evolves entirely through player interaction — no scripted quests, no scripted economies, no pay-to-win.

**Download:** the latest build for Linux and Windows is on the [releases page](https://github.com/Tubaleviao/project-nihon/releases/latest). It ships with placeholder art (simple shapes and CC0 textures), since the production art is private; the game is fully playable with it. See [CHANGELOG.md](CHANGELOG.md) for what each version holds.

Licensed under the [MIT licence](LICENSE). Want to help? Read [CONTRIBUTING.md](docs/CONTRIBUTING.md). The private `assets-prod/` art submodule is not covered by this licence.

Wiki (the design bible, generated from the fabric): [tubaleviao.github.io/project-nihon](https://tubaleviao.github.io/project-nihon/)

Discussions (proposals and decisions): [github.com/Tubaleviao/project-nihon/discussions](https://github.com/Tubaleviao/project-nihon/discussions)

The entire game design bible — materials, skills, creatures, items, world systems — is authored as a [Newel](https://github.com/Tubaleviao/newel) fabric and generated into documentation, runtime assets, and Godot resources.

---

## Gameplay

<p align="center">
  <img src="docs/media/explore-2026-10-25.gif" alt="Walking across voxel hills at noon with the HUD, window dock, minimap and hotbar on screen" width="640">
  <img src="docs/media/crafting-2026-10-25.gif" alt="Chopping a tree in a forest, then the inventory and technology windows: research Basic Carpentry, set down a bench and craft planks in the crafting window" width="640">
  <img src="docs/media/combat-2026-10-25.gif" alt="Walking up to a wolf pack and fighting it; a killed wolf leaves a body that needs a knife to harvest" width="640">
</p>

<sub>Captured from the public build, which uses placeholder art. Earlier captures are kept in <code>docs/media/</code>.</sub>

---

## Quick start

```bash
npm ci            # or `npm install` to resolve the lockfile fresh
npm run validate  # validate the fabric against the schema
npm run inspect   # list all entities by name
npm run generate  # generate the design bible into bible/
```

Run the game with Godot 4.7 from the repository root. Running the tests, the two-client network harness, and the full fabric-first workflow are covered in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

### Testing

The unit suite (`-- --run-tests`), the two-client network harness (`tools/net_harness.sh`) and the playtest bot (`-- --playtest-bot`) are described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#testing). To see how the server holds up under a crowd, run the stress test locally:

```bash
STRESS_MAX=32 STRESS_PROFILES=lan GODOT=/path/to/Godot_v4.7-stable_linux.x86_64 tools/stress.sh
```

It boots a dedicated server, a watching client and a process of scripted bot players, walks them in five patterns at growing crowd sizes, and writes `stress/report.md` (the largest crowd that met every budget, and the ranked bottlenecks) and `stress/report.json`.

The crowd the host supports today (Phase 163, `lan`, one desktop machine): 64 players standing together (`cluster`) or crossing a pole (`pole`), 32 walking across AOI cells (`cross`), 16 spread out (`spread`) or joining and leaving every few seconds (`churn`). The starting point is [docs/perf/crowd-baseline.md](docs/perf/crowd-baseline.md); the `stress` CI job fails if any of these drops below the baseline. How many players one dedicated server holds, with the bots on another machine, is in [docs/perf/server-ceiling.md](docs/perf/server-ceiling.md).

---

## Status

More than 340 phases shipped so far (the [roadmap history](docs/roadmap-history/README.md) has their specs): voxel terrain on a whole planet with continents, biomes, mountain ranges, lakes and rivers, day/night and weather; mining, building and station-gated crafting; a technology tree and research; rigged, animated creatures with pack behavior, bodies that collide, combat, taming, mounts and harvesting; settlements and clans; character creation, attributes and a character sheet; a guided first hour with a tutorial and a bed that sets your spawn point; host-authoritative multiplayer with persistence; waystone fast travel; fast admin flight; a main menu and an Esc menu; and English and Brazilian Portuguese UI.

Next, in the owner's priority order: the fixes from the latest playtests and repository review, then moderation tools, farming, and experience for exploring, trading and leading. A human playtest stays a standing checkpoint, played when the owner has time. The [Development board](https://github.com/users/Tubaleviao/projects/2) has the open phases in priority order, and [docs/roadmap/](docs/roadmap/README.md) their specs and the deferred ideas. Completed phases are archived in [docs/roadmap-history/](docs/roadmap-history/README.md) with their full spec and acceptance criteria.

Production art lives in a private `assets-prod/` git submodule (Git LFS); the public repo ships placeholders. See [assets/README.md](assets/README.md).

---

## Contributing

See [CONTRIBUTING.md](docs/CONTRIBUTING.md) for how to build, test and open a pull request, [CODE_OF_CONDUCT.md](docs/CODE_OF_CONDUCT.md) for how we work together and [SECURITY.md](docs/SECURITY.md) for reporting a vulnerability privately. Third-party material is listed in [THIRD_PARTY.md](THIRD_PARTY.md).

Major design decisions follow the community governance process described in the `CommunityOwnsTheFuture` principle — propose publicly, ratify by contributor consensus. See the constitution fabric for the full set of principles and current decisions, and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for branching, PR and testing conventions.
