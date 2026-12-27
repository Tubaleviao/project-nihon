# Roadmap history — Phase 298

## Phase 298 — The server list: a registry and the Join screen's public list

Needs Phase 297. A server that wants to be public announces itself to a registry, and the Join screen lists the
public servers.

- **Registry role.** A new headless boot role, `--registry [port]`, in the same Godot build (no second stack to
  maintain). It keeps an in-memory table of public servers and answers list queries over TCP with
  length-prefixed JSON, every message size-capped.
- **Heartbeat.** A dedicated server started with `--public` (and a listen host that ticks "Show in server list")
  sends a heartbeat every 30 s over TCP (so its source address cannot be spoofed): game port, status port,
  world name, region tag, protocol version, players, max players. A dual-stack host heartbeats over IPv4 and
  over IPv6, and the registry lists each family's address it has verified. The registry takes the IP from the
  heartbeat's source, never from its body, and lists a server only after it answers a status query sent back
  to that IP and status port (so a heartbeat cannot list someone else's IP).
  An entry missing three heartbeats is dropped. Heartbeats are rate-limited per address, with a cap on servers
  per address.
- **Registry list.** The registries a client and a server use are a list in settings, seeded from a file in the
  repository (`config/registries.json`) so a community can run its own; empty means no public list.
- **Join screen.** A "Public servers" tab: the client fetches the list, then queries each server's status port
  itself (bounded parallelism, timeouts) and shows name, players, ping, version and a "can't join: other
  version" mark. Sort by ping or players, filter by text and "hide full". Clicking a row fills the address and
  joins. The list is cached on disk and shown at once on the next open while it refreshes.
- Region tags and every column header, filter and error are `I18n.t()` keys; dates and numbers go through the
  locale formatter.

**Acceptance criteria**
- Suite: the registry table adds an entry only after a successful back-probe; drops it after three missed
  heartbeats; ignores an address in the heartbeat body; enforces the per-address cap and rate limit; caps
  message size.
- Suite: list codec round-trip; a list over the cap is truncated, not trusted.
- Net harness: a registry, two `--public` hosts and a client on loopback; the client's list shows both hosts
  with players and ping; one host stops and drops out of the list within 100 s; the client joins the other
  from the list.
- Suite: every new key exists in both `en` and `pt_BR`.

**Done** (2026-11-24). `--registry [port]` (`BootWiring.start_registry`, default TCP 7700, dual-stack) is a headless
process holding `RegistryTable` and nothing else. The wire (`src/networking/registry_wire.gd`) is one length-prefixed
JSON frame each way per connection (`RegistryExchange`): a request at most 1 KiB, a list reply at most 64 KiB and 256
entries, each exchange on a 5 s deadline; a frame over its cap is never read past its length. The table keys an entry
by the connection's source IP and the heartbeat's game port (an `ip`/`address`/`host` in the body is never read),
lists it only after a status query sent back to that IP and the heartbeat's status port is answered from that IP
naming that game port (a new status port is probed again; an unverified entry whose probe goes unanswered is dropped
at once), re-asks a listed entry's status port on each heartbeat and lists the player counts of that answer, never the
heartbeat's, drops it 92 s after its last heartbeat (three missed 30 s heartbeats plus 2 s), and caps, per address
bucket (an IPv4 address or an IPv6 /64), 4 servers, 8 heartbeats per 30 s, 4 open connections and 20 list queries per
10 s; in all 4,096 entries (256 unverified) and 64 connections. The list reply is encoded once per table change. A host heartbeats with `--public` (a dedicated server) or "Show in server list" on the Play page (a
listen host, with a region picked beside it), over TCP to each registry's first IPv6 and first IPv4 address (`RegistryClient.families`), and only with
its status port open; `--region <tag>` (`sa`, `na`, `eu`, `af`, `as`, `oc`, shown as `menu.region.*`) and `--save-dir`
(a second server on one machine) came with it. The registries are `--registries a,b`, else the player's list under
`registries` in `user://settings.json` (edited on the Public servers tab), else `config/registries.json` (empty: no
public list until a community runs one; exported with the game). The Join page has two tabs; Public servers
(`src/menu/public_servers.gd`) shows the cached list (`user://server_list.json`, read back through the same decoder)
at once, fetches every 15 s while open, queries each server's status port itself (16 at a time, 2 s timeout; an answer
from another IP or naming another game port is ignored; servers never heard from are asked first, in random order),
shows a dual-stack host once (an IPv4 and an IPv6 row on one game port whose answers agree), with world, region,
players, ping and version, and lets a row be joined only once the server answered this client on this protocol
(another protocol is marked "Can't join: other version");
sorts by ping or players, filters by name or region and hides full servers; a row fills the address and joins.
Numbers go through `I18n.number`. Suite `registry_tests.gd` (table rules, wire caps, list codec and truncation, real
loopback registry on 127.0.0.1 and ::1, the tab, boot flags, registry list, catalog); `tools/registry_harness.sh` (CI
job `registry-harness`, both loopbacks): a registry, two `--public` servers and a `--menu-public-join` client: both
listed with players and ping, the stopped one leaves the list 90 s after it stopped, the client joins the other from
it. Folded in #744: `ServerConnector`'s preload no longer shares a line in `game_root.gd`, and the two-client harness
already runs under a 480 s CI deadline (a full local run is about 5 min). Two-family dedupe on the client is by the
status answer, so a registry may list a host twice; a server that mirrors another's live status answer can still
pose as its other family until Phase 299 signs entries.
