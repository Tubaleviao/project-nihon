# Deferred ideas

Work that is wanted later and has no phase of its own yet, in no particular order. An idea becomes a phase when it gets
a spec file here and an issue on the board.

- **Own launcher and website accounts** (owner, 2026-12-11) — the Steam build updates through SteamPipe and
  never patches itself (Steam's file verification would undo it). When the game's website sells it, a launcher
  for that channel downloads releases signed with a hybrid Ed25519 + ML-DSA-65 key kept offline, and checks both
  signatures before running anything. The website serves HTTPS with the hybrid `X25519MLKEM768` key exchange
  (a recent Caddy does it by default), hashes passwords with Argon2id, and its accounts hold the player keys of
  Phase 227, with Steam login as one linked sign-in method rather than the identity itself.

- **Fast travel beyond waystones** — a planet takes about 4.5 days to walk around (Phase 238: 2,000 km; the open continent is crossed in about a day and a half). Phase 125 added
  waystones, Phase 216 mounts, and boats and roads are Phases 234–235. Ships for crossing oceans
  between continents remain.
- **Physics ragdolls** — Phase 157 animates deaths with a host-chosen landing spot and authored
  clips, so the headless server stays deterministic. A client-only ragdoll blend on top is later
  polish.
- **Public wiki deployment** — done in Phase 258 (filed 2026-11-12; deferred from Phase 9 until then).
- **Voxel techniques from GDVoxelPlayground** — <https://github.com/JorisAR/GDVoxelPlayground>
  (MIT) was evaluated and not adopted wholesale: it ray-marches a fixed 128³ GPU grid, which does
  not fit an unbounded streamed world with a headless server. Worth borrowing later, CPU-side and
  deterministic: **WFC** for ruins, villages and dungeons, and a **brick occupancy map** if meshing
  becomes the bottleneck.
- **Ruins (was Phase 339)** (deferred by the owner, 2026-12-17) — deterministic WFC ruins stored in chunk records
  with a loot chest. Ruins only make sense once the game has a history of the world (who lived where, and what
  happened to them) for them to come from; filed again after such a system exists, built on it. Its spec is
  [phase-339.md](phase-339.md).
- **Raids** (dropped 2026-10-31, was Phase 200) — a warned, bounded creature attack on a village. Not wanted for now. Its spec is in git history (ROADMAP.md before PR #540).
- **Clan skills** — abilities (such as teleporting every member to one place) for the two or three members who contribute most to a clan. Contribution is to be defined, probably as a share of members' experience given to the clan. Clan tiers (Phase 210) give nothing until then.
- **Elder buildings** — buildings only a clan's top contributors can build. To be designed.
- **Settlement against settlement** — Phase 205 lets anyone destroy a structure they do not own. Organized sieges, wars and disputes between clans need governance and fairness rules first.
- **Fishing and Farming** (owner, 2026-11-14) — two more `gathering` skills (Phase 274). Neither
  system exists yet; each skill is added with its system so no skill is filed without an XP source.
- **Real cross-region multiplayer run** — Phase 135 emulates WAN profiles in the harness. A run
  between real regions remains.
- **Automatic LOD mesh decimation** — simplified meshes are hand-authored (Phase 23).
- **Dynamic impostor re-bake** — impostor billboards are baked offline. A live re-bake on palette
  change is deferred from Phase 23.
- **Server sharding (last, not before maturity)** — split the authoritative simulation across
  servers by region once one headless server (Phase 27) with spatial hashing (Phase 28) and
  interest management (Phase 29) saturates. No structural change is needed before then. Revisit
  when Brazil-region load approaches one server's ceiling.
