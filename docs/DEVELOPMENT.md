# Development

How Project Nihon is built, tested and shipped. For the player-facing overview see the [README](../README.md).

Project Nihon follows a **fabric-first** discipline: every gameplay system is defined in the Newel fabric before it is implemented in GDScript. The flow is:

```
fabric/ (design)  →  npm run generate  →  godot/  (Godot resources)
                                    →  bible/  (design bible)
                                    →  wiki/   (player wiki)
```

## Phases and slices

Each roadmap phase ships as one or more **slices** — self-contained GDScript nodes that communicate primarily through `GameBus` typed signals. A slice owns its data and exposes pure-function projections for the test suite and the UI layer.

Slices do **not** hold each other by default. The bus carries every *event* and *intent*; `game_root` wires a small, curated set of cross-slice references only where a signal cannot carry the context — a slice needs to **query** another slice's data (e.g. `creature_slice`, `inventory_slice`, `terrain_slice` to resolve an entity or read counts), and the UI slice holds references to the data slices to render their projections and drive player actions. The invariant is that these references are for **read-only queries and projections**: every state *mutation* still flows through the bus (an intent signal in, an authoritative `*_synced` / `*_resolved` signal out), never through a direct method call that mutates another slice's state.

**Wire positions.** Every position that crosses the network (`player_moved`, stations, snapshot players, placement) is a `{chunk, local}` dictionary checked by `WorldPos.is_wire`: exactly two integer-valued chunk coordinates (X within one lap of the world, Z between the poles plus fold slack) and three finite local metres. A malformed position is dropped, never clamped.

## Adding a new system

1. **Model it in the fabric** — add entities, fields, state machines, and behaviors in `fabric/`. Run `npm run validate` before touching any GDScript.
2. **Generate** — run `npm run generate` to emit updated `.tres` resources into `godot/` and regenerate `bible/` and `wiki/`.
3. **Check drift** — run `npm run check-drift` to confirm the IR snapshot is up-to-date before importing in Godot.
4. **Implement the slice** — add `src/<system>/<system>_slice.gd`; build it in `src/core/game_root.gd` and put its bus handlers in `src/<system>/<system>_wiring.gd` (add the module to `_wirings`); add bus signals in `src/core/bus.gd`.
5. **Write tests** — extend the matching `src/tests/suites/<system>_tests.gd` (register each test in its `register()`; new files go in `SUITES` in `src/tests/test_suite.gd`) with at least one test per acceptance criterion before marking the phase done.
   A phase that changes world-generation output (heights, biome placement, climate, continents) also bumps `TerrainSlice.WORLDGEN_VERSION` and adds a line to its history comment, so older saves are flagged on load.
6. **Open a PR** — phases ship as pull requests; titles follow `feat(<system>): <short description>`. PRs for design changes to the fabric are separate from implementation PRs.

## Testing

Four entry points; the first two are deliberately separate:

```bash
# 1. The unit suite. Runs synchronously on boot — no frames, no sockets — so it is fast
#    and its GameBus emissions cannot leak into world state. About 26,000 assertions.
#    Add --test-filter=<substring> after `--` to run only matching tests while iterating
#    (the registration and orphan audits still run; a filter that matches nothing fails).
/tmp/godot/Godot_v4.7-stable_linux.x86_64 --headless --path . --quit -- --run-tests

# 2. The two-client network harness (Phase 39). Boots one host process and one client
#    process on loopback, drives a scripted session over real ENet, and asserts the two
#    sides' log lines agree. Needs a Godot 4.7 binary:
GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/net_harness.sh
# The short second scenario, on a world with a planet bake (Phase 387):
NET_HARNESS_WORLD=baked GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/net_harness.sh
#    Phase 297: NET_HARNESS_ADDRESS=::1 runs it over IPv6 loopback (CI runs both), and
#    NET_HARNESS_PORT moves it off 7777 (and the status port off 7778), e.g. beside a live server.

# 2b. The server-list harness (Phase 298). A registry, two `--public` dedicated servers ("Alpha" and
#    "Beta") and a client that opens the main menu's Public servers tab, on loopback: the list must
#    show both with players and ping, Alpha (stopped by the driver) must leave it within 100 s, and
#    the client then joins Beta from it. Phase 299: a second registry must list both hosts by
#    gossip, keep Beta after the first stops, and with both down a client joins Beta from its
#    cached list. About 4 minutes. REGISTRY_HARNESS_ADDRESS=::1 runs it on IPv6;
#    REGISTRY_HARNESS_PORT (default 7720) is the base of the seven ports it uses.
GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/registry_harness.sh

# 3. The same harness under a link profile (Phase 135): lan, wan_br (60 ms ± 15 ms, 1% loss)
#    or wan_bad (200 ms ± 60 ms, 5% loss, 256 kbit/s). NET_PROFILE is passed to both
#    processes as `--net-profile`; step timeouts scale with the profile's round trip. An
#    unknown profile name is refused at boot (exit 2). Under a bandwidth cap the harness
#    host mutes creature position deltas, which alone exceed 256 kbit/s per client.
NET_PROFILE=wan_bad GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/net_harness.sh

# 4. The crowd stress run (Phase 162). A dedicated server, one watching client and a bot
#    process with n light clients, per walk pattern (cluster, spread, cross, pole, churn) and
#    crowd size (16, 32, 64, 128, 200), under each link profile. Writes stress/report.json and
#    stress/report.md: the largest crowd that met every budget per pattern, and the ranked hot
#    spots. Exits 1 only on a hard failure (crash, a frame over 2 s, a bot dropped without a
#    reason, a peer record left behind). The default ladder (up to 64 bots, 15 runs) takes a while and a full one (to 200) longer; narrow it with
#    STRESS_MAX, STRESS_PATTERNS, STRESS_PROFILES and STRESS_SECONDS:
STRESS_MAX=32 STRESS_PATTERNS="cluster churn" STRESS_PROFILES=lan \
  GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/stress.sh
```

The stress run's three roles are user args too: `--server --stress-host <out.json>` (the host
recorder), `--net-harness client --stress-watch <out.json>` (the watcher, which runs the shipped
client boot instead of the harness scenario) and `--stress-bots <n>` (the bot process, debug builds
only). `tools/stress.sh` wires them together with a "steady" file (the bots have all joined; the host
and the watcher sample only while it exists) and a "stop" file. The host recorder empties and uses
`user://stress/server/`, never a real save. The watcher, like the harness client, writes the cached
client identity.

**Split mode (Phase 250).** To measure the server without the bots stealing its CPU, run it on one
machine and the bots on another: `STRESS_ROLE=server tools/stress.sh` on the server (UDP 7777 and TCP
7778 open), then `STRESS_ROLE=bots STRESS_SERVER=<addr> tools/stress.sh` on the bots' machine, which
drives the ladder and builds the report (with a Machines table for both). The "steady" and "stop"
handshake and the host and watcher reports cross a TCP side channel (`tools/stress_ctl.py`).
`STRESS_LOOPBACK_SPLIT=1` runs both roles on one machine, as CI does. Numbers: [docs/perf/server-ceiling.md](perf/server-ceiling.md).

`--run-tests` and `--net-harness <host|client>` are **user args**, so they go after the
`--` separator. The harness cannot live in the suite — an `ENetMultiplayerPeer` only
delivers when the tree ticks, and the suite has no frames to give it — so it is its own
boot mode; the purely computational half of it (the step table, the log-line format and
parser, the convergence verdict, the target selection) is still registered in the suite
and covered on every boot.

## Hosting: ports, IPv6 and LAN discovery

Run a dedicated server through `tools/run_server.sh` (Phase 386): Godot delivers nothing on SIGTERM, so a server started
directly dies at once and loses what happened since its last save. The script turns SIGTERM and Ctrl+C into the server's
shutdown request and waits for the full save; give systemd or docker at least 60 s before they kill.
`tools/check_server_stop.sh` tests it.

Phase 297. A listen host and a dedicated server take these user args (after `--`):

| Flag | Default | Meaning |
|---|---|---|
| `--port <n>` | 7777 | The game port (UDP, ENet). |
| `--bind <addr>` | `*` | The address to listen on. `*` is one dual-stack socket (IPv4 and IPv6; IPv4 alone where the OS has no IPv6). |
| `--status-port <n>` | game port + 1 | The UDP status port that LAN discovery and the Join screen's ping ask. `0` turns it off. |
| `--max-joining-per-address <n>` | a quarter of the slots, at least 8 | How many connections from one address (an IPv6 /64 counts as one) may be on the handshake and character screens at once; more are closed. Players in the world do not count, and neither does loopback. Raise it for a server behind a relay or proxy on another machine; `0` turns it off. |
| `--world-name <text>` | the menu world's name | What the status answer calls a dedicated server's world. |

A player types `host`, `host:port`, `1.2.3.4:port`, `[2001:db8::1]:port` or a bare `2001:db8::1` (no port) on the
Join screen or after `--client` (one rule, `src/networking/net_address.gd`). A host name with both IPv6 and IPv4
addresses is raced on the status query (IPv6 first, IPv4 250 ms later, Happy Eyeballs). A host behind IPv4 CGNAT can
be reached on its IPv6 address with a firewall rule for the game port and the status port, without a port forward.

The status answer and the join handshake carry `ServerStatus.PROTOCOL_VERSION`; bump it when an old client would
misbehave against a new host (or the reverse). A client and a host of different versions refuse each other with a
`menu.join.fail_protocol_*` reason.

Since Phase 323 (protocol 2) the game port speaks ENet over DTLS only; there is no plaintext fallback. A host makes
a self-signed RSA key and certificate the first time it hosts (one owner-only file, `host_dtls.pem`, in the save
folder of a dedicated server and in `user://` for a listen host) and reuses them after that; deleting it makes a
new pair on the next boot. A client joining a typed address asks the host's status port first and does not dial a
host of another protocol (it shows the `menu.join.fail_protocol_*` reason; with no status answer in 1 s it dials anyway). Community servers have no CA-signed certificate, so a client pins
the host's (Phase 228): its first, unverified connection reads only the `server_hello`, which carries the
certificate and the host key's signature over `dtls|<host fingerprint>|<certificate hash>`; it then reconnects with
DTLS pinned to that certificate, and the join proof signs the certificate hash too (`src/networking/host_tls.gd`). A
man-in-the-middle can no longer terminate DTLS on both sides and relay the key handshake. A typed address with no
known host key stays trust-on-first-use. The status
port, LAN discovery and the registries stay plaintext: they carry only public listing data.

Since Phase 228 (protocol 4) a client is its key: `user://identity/player_key.json` (owner-only, made on first boot;
`--identity-dir <user://…/>` points a second client on one machine at another folder, since a host refuses a key a
live peer holds). Before anything else the host challenges the client (`key_hello` → `key_challenge` with the host's
key and a nonce → `key_proof`, a signature over `join|<host fingerprint>|<nonce>|<DTLS certificate hash>` → `key_accepted` or `key_refused`
with a `menu.join.key_*` reason, `src/networking/join_auth.gd`) and reads no other intent from the peer until then.
Accounts are bound to key fingerprints in the world record's roster; a pre-Phase-228 cached id is bound once to the
first key that presents it.

Phase 230 (portable characters): a host signs a progress delta (the skill XP a character gained in it since the last
one) with its host key at every autosave and at shutdown (`progress_delta` packet); the client keeps verified deltas in
`user://characters/<id>/` and presents the last played character's with `join_intent`. The world's import policy decides
which count: `local` (default, ignores them), `trusted` (only listed host keys: `--trusted-host <fingerprint>`, repeatable)
or `open` (any host key; unsafe), set with `--import-policy` or on the Play page. Bounds come from
`CharacterPortability.importBounds`; the host keeps its issuer state and import ledger in `portability.json` beside its
host key (`src/networking/portability_host.gd`, `character_import.gd`).

## The public server list: registries

Phase 298. A registry is the same build started with `--registry [port]` (default TCP 7700, dual-stack): a headless
process that keeps a table of public servers in memory and answers list queries. Every message is a length-prefixed
JSON frame with a size cap (`src/networking/registry_wire.gd`).

| Flag | On | Meaning |
|---|---|---|
| `--registry [port]` | a registry | Run as a registry and nothing else. |
| `--public` | a dedicated server | Announce this server to the registries every 30 s (a listen host: "Show in server list" on the Play page). Needs the status port. |
| `--registries <a,b>` | any | The registries to use, overriding the player's saved list and `config/registries.json`. |
| `--region <tag>` | a dedicated server | `sa`, `na`, `eu`, `af`, `as` or `oc`; shown translated in the list. |
| `--public-address <ip>[,<ip>]` | a dedicated server | Phase 392: the IPv4 and IPv6 address to be listed at, when the registries might not agree on it. |
| `--save-dir user://…/` | a dedicated server | Its own save folder (two servers on one machine). |
| `--registries <a,b>` | a registry | Phase 299: the other registries this one gossips with (none without the flag). |
| `--gossip-s <seconds>` | a registry | Phase 299: seconds between gossip rounds (default 180). |
| `--peer-list` | a dedicated server | Phase 299: also serve the list this server has seen, on TCP at its game port, as a registry that gossips with its registries. |

A heartbeat goes over TCP, so its source address cannot be spoofed, and once over each address family the registry
resolves to. The registry refuses an entry whose signed address is not the connection's source, and lists the entry
only once that IP answers a status query on the heartbeat's status port. An entry that misses three heartbeats is
dropped (about 90 s); its player counts come from the registry's own status queries. Per address (an IPv4 address or
an IPv6 /64): at most 4 servers, 8 heartbeats per 30 s, 20 list queries per 10 s and 4 open connections; in all 64
connections and 4,096 entries, 256 of them unverified. A community runs its own registry and lists it in `config/registries.json` (the seed for a new install) or
in the Join screen's Public servers tab (saved under `registries` in `user://settings.json`). An empty list means no
public list. Clients query each listed server's status port themselves for the ping, players and version they show,
and cache the last list in `user://server_list.json`.

Phase 299: every host has an Ed25519 key and a world id (`host_key.json`, beside its DTLS certificate). A heartbeat is
the host's signed entry with a sequence number. The status answer is signed over the query's 16-byte nonce. A
registry lists an entry only when its back-probe comes back signed by the entry's key, so a copied entry announced
from another machine is never listed. Registries gossip their listed entries, and each back-probes what it is told
before listing it. A client merges every registry's answer by host key, trying the highest sequence number first. It shows
a row only when the entry's signature holds and its own status query came back signed by that key. The row also
shows the key's short fingerprint. The recent servers remember the key from the last join and warn when an address
answers for another key. Ed25519 runs natively (`NativeEd25519`) or on the GDScript reference; on the reference a
host signs at most 2 status answers a second.

Phase 392: the entry also signs the address it is listed at (`nihon-entry-v2`), so a relay that passes status queries
on cannot be listed for someone else's server; the registry, gossip and the client each drop an entry given anywhere
else. A host learns its address by asking its registries (`{type: "address"}`) at the start of each round. It signs one
of its machine's own addresses, or the one most registries name (the first in its list decides a tie), or only what
`--public-address` says. Entries and sequence numbers are per host key: a registry keeps another key's entry at the
same address beside a server's, and a client keeps the newest entry per key and address family from each registry and
tries them in turn, so junk entries hide nothing. Hosts, registries and clients from before Phase 392 do not list or
see newer ones, so update a registry together with its servers.

## Admin commands

The host runs every chat command and checks who typed it. An admin is the host's own local
player, or a player id listed in `user://admins.json` (a JSON array of ids). The host re-reads the
file when it changes, so adding or removing an id takes effect mid-session. `/help` lists the
commands a player may use.

| Command | Effect |
|---|---|
| `/tp <x> <y> <z>` · `/tp <player>` · `/bring <player>` | Teleport |
| `/give <item> [quantity] [player]` | Create items |
| `/kill [player]` | Kill a player |
| `/kick <player> [reason]` | Disconnect a player; they may come back |
| `/ban <player> <duration> [reason]` · `/unban <player>` · `/bans [page]` | Keep a player out; list who is banned |
| `/mute <player> <duration> [reason]` · `/unmute <player>` · `/mutes [page]` | Drop a player's chat and private messages; list who is muted |
| `/say <message>` | Global announcement |
| `/weather <state> <hours>` | Override the weather of your cell |
| `/time <hh:mm>` · `/time +<hours>` | Move the host clock forward (never back) |
| `/speed <0.1–30> [player]` | Walking speed multiplier for the session |
| `/fly [player]` | Toggle flying (Space climbs, Ctrl sinks) |
| `/heal [player]` | Fill a live player's health (does not revive) |
| `/regen world confirm` | Regenerate the terrain from the current generator |

The Admin window (**O**, a dock box shown only to admins) types the same commands, so it adds no
authority of its own. `/regen world` keeps players, inventories and stations. It moves the save's
regions folder aside to `regions.regen-<unix time>` as a backup (move it back by hand to undo),
empties the host's memory of the old ground and tells every client to drop its copy.

A duration is `30m`, `12h`, `7d` (up to 365 days) or `perm`. A ban binds the player's key, not the name, and another admin
cannot be kicked, banned or muted. The lists are in `moderation.json` in the world's save folder (`user://server/` by
default) and every action is a JSON line in `moderation.log` beside it. Stop the host before editing either by hand; entries
that are not valid are logged and the file is copied to `moderation.json.broken` (`.broken-2`… when that name holds another file). Restoring a
backup keeps the lists as they are now, unless the file no longer parses: then the snapshot's is used.

## Branching strategy

| Branch prefix | Purpose |
|---|---|
| `feat/<system>` | New phase implementation |
| `fix/<area>` | Bug fix in an existing slice |
| `docs/<topic>` | Roadmap, wiki, or bible updates |
| `fabric/<topic>` | Fabric-only changes (no GDScript) |

`main` is the stable branch. All work goes through pull requests; direct pushes to `main` are not permitted except for generated artifact updates (`bible/`, `wiki/`, `godot/`).

## CI and perf workflows

Pull requests run `ci.yml`: the gates whose verdict does not depend on how fast the runner is (the suite,
fabric and drift checks, the boots, the loopback harness, the exports, and the playtest bot with
`--playtest-timing-report-only`, which reports the flight coverage and the revisit worker share instead of
failing on them). The loopback harness gets a 480 s deadline and one retry: a real bug fails both runs.

`perf.yml` holds the machine-speed gates: the playtest's 3-run budget median, the native-vs-fallback stream
rate and the slow-machine flight, the crowd stress ladder, the clan loop, the wan_bad and wan_br harness
runs and the release-build flight. It runs on every push to `main` (but one that changes only prose), nightly, by hand (the stress inputs
are there), and on a pull request labelled `perf`. Label a PR that touches the host's hot path
(`src/networking`, `src/terrain`, `src/persistence`, `src/world`, `src/core`, the stress or playtest
tooling) so a regression fails the PR and not `main` after the merge. The clan loop's verdict is about the game's rules,
not the machine, so it also runs on every pull request that touches gameplay code, without the label.

The playtest's walk and craft budgets are relative to the runner: each run times a fixed calibration workload and the gate scales
them by it. A budget changes only with an entry and a cause in its `history`
([docs/perf/playtest-baseline.md](perf/playtest-baseline.md)).

Actions are pinned to a commit with the version in a comment (`uses: owner/name@<commit> # v1.2.3`), and Dependabot moves
both. Every workflow states its `permissions:`. A job that needs Godot uses `./.github/actions/godot` (`templates: true`
adds the export templates), and any other file a workflow downloads goes through
`tools/fetch_verified.sh <url> <sha256> <dest>`. In CI, beside actionlint, `tools/check_workflows.sh` checks the
`permissions:` blocks, the pins and that no script is piped from the network into a shell.

## Wiki site

The generated `wiki/` and `bible/` markdown is rendered to a static site (no framework) by `site/build.mjs`:

```bash
cd site && npm ci && node build.mjs   # output in site-dist/ at the repo root
```

The build exits 1 and names the file and the broken link when an internal link is broken. `pages.yml` runs the
same build on pull requests that touch `wiki/`, `bible/`, `fabric/` or `site/`. It deploys to GitHub
Pages on pushes to `main` only once the `PAGES_ENABLED` repository variable is `true` (enabling Pages
and Discussions is tracked in issue #817).

## Git hooks

Run `tools/install_hooks.sh` once per clone (it sets `core.hooksPath` to `.githooks`, which worktrees
share). The pre-commit hook runs `tools/check_uids.sh` on what is staged, so a new `.gd` or `.gdshader`
without its `.uid` sidecar fails at commit time instead of in CI (the most frequent CI failure in
November 2026). Generate missing sidecars with `godot --headless --path . --import` and stage them.

## Flaky gates

A gate that fails three times on `main` with no code change that explains it is demoted to report-only
the same day (its numbers still go in the report), and an issue is opened to make it decisive again.
A gate that is red half the time stops meaning anything. `tools/check_gate_health.sh` prints the
failure count per job over the last 40 `main` runs of `ci.yml` (`GATE_WORKFLOW=perf.yml` for the perf
workflow); the scheduled `Gate health` workflow checks both daily and fails when any job is over 10%.
A cancelled or timed-out job counts as red like a failed one: it gave no verdict and the jobs behind it never ran.
A gate whose verdict is a machine-speed number belongs in `perf.yml`, not on the pull-request path.

The playtest `walk` step is the worked example (Phase 253): its distance, ground and state checks are
decisive, its gait numbers are report-only, and the clip itself is pinned by a suite test
(`animation: the walk clip's feet alternate lead within one cycle`).

## Releasing

A release is a `v*` tag on `main`; `.github/workflows/release.yml` does the rest. The version is
`application/config/version` in `project.godot` (the main menu shows it in a corner); `package.json` and its lock repeat it.

1. Bump `config/version` in `project.godot` (`major.minor.patch`), and run
   `npm version <version> --no-git-tag-version` so `package.json` and its lock say the same (`tools/check_version.sh`
   fails in CI when they differ, or when the version is older than the latest release tag).
2. Add a `## v<version>` entry at the top of `CHANGELOG.md`: what shipped, a paragraph per arc. CI fails
   (`tools/check_changelog.sh`) while the version has no entry, and the entry becomes the release notes.
3. Merge through a pull request as usual. A PR that touches something a release depends on (`release.yml`,
   `export_presets.cfg`, `project.godot`, `CHANGELOG.md`, the changelog, assets-pin and export-playtest scripts, the playtest
   bot, `native/`; the list is the workflow's `pull_request.paths`) runs the release workflow as a dry run; any branch can run one by hand
   (`gh workflow run Release --ref <branch>`).
   A dry run builds, exports, plays the bot and uploads the packages as an artifact, but publishes nothing.
   A release PR that changes only `CHANGELOG.md` and the version in `project.godot`, `package.json` and its lock (`tools/version_only_change.sh`)
   takes the fast path: CI runs its light jobs (the changelog check included) and the Release dry run only
   checks the version, so it is green in a few minutes. The code it tags is the last green `main`, and the tag's
   run still builds and plays it. Bump `assets-prod` in its own `assets-prod:` PR first: it gets full CI.
4. Tag the merge commit and push the tag: `git tag v<version> <sha> && git push origin v<version>`. The
   workflow refuses a tag that does not match the project version, in its first job, before any build. It
   also refuses a tag whose `assets-prod` pointer is not the private assets repo's `main` HEAD
   (`tools/check_assets_pin.sh`, reading that repo with the `ASSETS_DEPLOY_KEY` secret, the private half of
   a read-only SSH deploy key on it), because players' `assets.pck` is built from the release's pin: bump
   the pointer in an `assets-prod:` pull request first. Run `tools/check_assets_pin.sh` before tagging to check.
5. Watch the run (`gh run watch`). It builds the native library on Linux and Windows (reusing the SCons
   object caches CI saved on `main`, so unchanged `native/` sources only link), exports Linux and
   Windows, plays the bot's `create`, `walk` and `mine` steps on the Linux export under xvfb, and only
   then creates the GitHub Release with six assets: the Linux and Windows games, the Linux and Windows native libraries, the planet bake `.bin`
   and its `.sha256`. There is no macOS build (the `macOS` export preset stays for local use, and nothing tests it).
6. Smoke-test each download on its platform: it starts, the menu shows the new version, a new world loads.
   File what breaks as an issue against the release.

## Design decisions

Major design decisions follow the community governance process described in the `CommunityOwnsTheFuture` constitution principle. Proposals are tracked as fabric entities in `fabric/constitution/decisions.js` with a state machine (`proposed → accepted → superseded`). Significant decisions must be ratified by contributor consensus before implementation begins.

