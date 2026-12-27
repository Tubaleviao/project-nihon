# Roadmap history — Phase 297

## Phase 297 — Finding servers nearby: dual-stack IPv6, a status port and LAN discovery

Filed by the owner on 2026-11-22. Today a player joins by typing an address (main menu → Join server). The host
already listens on IPv4 and IPv6: `create_server` binds Godot's default `*` address as one dual-stack socket
(checked on Godot 4.7: a client reaches it on `::1`), but nothing tests that, and a bracketed IPv6 address
does not pass the Join form's rule. The port is fixed: the client always dials `DEFAULT_PORT` (7777), and an
address typed as `10.0.0.2:7777` passes the Join form's rule but is then handed to ENet whole, as a host name.
This phase is the base the server list (298, 299) builds on.

- **Address and port.** One parser (replacing `RecentServers.valid_address`, still shared by the Join form,
  `--client` and the recent-servers file) splits an address into host and port: `host`, `host:port`,
  `1.2.3.4:port`, `[v6]:port`, and a bare IPv6 literal, which never carries a port (`2001:db8::1` is the whole
  host). No port means `DEFAULT_PORT`. A host takes `--port <n>` (default 7777).
- **Dual-stack.** A listen host and a dedicated server keep the default `*` bind (dual-stack, and IPv4 alone where
  the OS has no IPv6), now covered by a test. `--bind <addr>` overrides it. The Join screen accepts IPv6 literals
  (`[2001:db8::1]:7777` and bare `2001:db8::1`), and a host name that resolves to both families is tried IPv6
  first, then IPv4 after 250 ms (Happy Eyeballs, RFC 8305), keeping whichever answers first. IPv6 does not lower
  latency; it matters because a self-hoster behind IPv4 CGNAT, common in Brazil, can be reached on IPv6 with only a
  firewall rule and no port forward.
- **Status port.** Every host answers a small UDP status query on a second port (default the game port + 1,
  `--status-port`, `0` turns it off). The answer: protocol version, game version, the game port, a world name,
  players online and max players. Names are the host's text, so they are shown as given, never
  translated; every label around them is an `I18n.t()` key. Anti-abuse: a query must be padded to at least the
  answer's size so the port cannot amplify a spoofed request; answers are rate-limited per source address; the
  answer has a fixed size cap; malformed queries are dropped without a reply.
- **Protocol version.** The status answer and the join handshake carry a protocol version. A client refuses to
  join a host whose version it does not speak and says so with a reason key (today an old client connects and
  misbehaves).
- **LAN discovery.** The Join screen sends the status query to the IPv4 broadcast address and the IPv6
  all-nodes link-local multicast group (`ff02::1`) on the default status port (broadcast enabled on the socket; the
  multicast query sent once per interface from `IP.get_local_interfaces()`, since a link-local group needs a
  scope), and lists every host that answers under "On this network", with its players and round-trip time,
  once per host even when it answers on both families. A row joins on click, using the game port from the
  answer.
- **Client round-trip.** The same query, sent to a known address, gives the ping shown beside each recent server.

**Acceptance criteria**
- Suite: the address parser accepts IPv4 and host names with and without a port, bracketed IPv6 with and
  without a port, and bare IPv6 (no port), returning the host and port for each; it rejects malformed input
  (a bad port, unclosed brackets, a scheme or path) with the existing `menu.join.error_address` key; `--client`,
  the Join form and the recent-servers loader agree on every case (the Phase 223 one-rule test).
- Suite: the status codec round-trips; a query smaller than the answer gets no reply; a query over the size cap
  or with a bad version gets no reply; the per-address rate limit drops the excess.
- Suite: a client with protocol version N refuses a host advertising N+1 with a reason key present in `en` and
  `pt_BR`.
- Net harness: a host and a client on `::1` (IPv6 loopback) connect and play the existing harness steps; the
  same on `127.0.0.1`. A LAN discovery query on loopback finds the harness host. Skipped with a logged reason on
  a runner without IPv6.
- Every new UI string is in `locale/ui.csv` in both columns.

**Done** (2026-11-24). `src/networking/net_address.gd` is the one address rule (`RecentServers.valid_address` is gone):
`parse` returns host, port and family for `host`, `host:port`, `[v6]:port`, `[v6]` and a bare IPv6 literal, and refuses
a scheme, path, whitespace, a zone (`%eth0`), an unclosed bracket and a port outside 1–65535 with
`menu.join.error_address`; `--client`, the Join form and the recent-servers loader all call it. A host takes `--port`,
`--bind` (default `*`, one dual-stack socket), `--status-port` (default the game port + 1, `0` off) and `--world-name`
(`BootWiring.parse_host_args` / `host_options`; a menu world answers with its own name). The status wire
(`src/networking/server_status.gd`) is binary and fixed-size: a query padded to the answer's 192 bytes (at most 512),
an answer of exactly 192 with the nonce echoed, protocol, game port, players, max players, a per-process instance id,
the game version and the world name (cut to their byte caps on a character boundary, control characters dropped).
`StatusServer` (a child of the networking slice while hosting) drops short, oversized, foreign and other-format
queries without a reply and answers at most 4 per source address and 200 in all per second. `PROTOCOL_VERSION` (1)
rides the status answer, a `server_hello` the host sends on connect, and every `join_intent` / `roster_intent`; a host
refuses an intent of another protocol (or none) with `protocol_refused` and drops the peer 0.5 s later, and a client
leaves on either with `menu.join.fail_protocol_newer` / `_older` (`GameBus.join_refused`). `ServerProbe` is the client
socket: queries matched to their nonce (a stray answer is ignored), names resolved on the resolver queue, LAN rows
merged by instance (one row per host, joined on its IPv4 address, at most 32, a faster newcomer replacing the slowest
row). The Join page lists "On this network" (world, players, round trip; another protocol listed but disabled),
re-asks every 3 s and drops a host silent for 7 s; Search again starts the list empty; a ping sits beside each recent
server. `ServerConnector.resolve_join` (a coroutine, one frame at a time: the window never freezes) resolves a name on
the resolver queue and races both families on the status query (IPv6, then IPv4 250 ms later, first answer wins, the
resolver's first address after 1 s) rather than on ENet, since a losing ENet attempt would leave a half-open peer on
the host. The status port's 200 answers a second are shared by all sources, so a spoofed flood can starve discovery
(not the game port) while it lasts: accepted for a convenience port. One deviation: Godot 4.7's sockets carry no IPv6 scope id (`ff02::1%eth0` is
accepted and the zone dropped, checked on this machine), so the `ff02::1` query goes out once, on the OS's default
multicast interface, not once per interface; IPv4 broadcast covers the rest of a LAN. Suite `discovery_tests.gd`
(parser, one rule, codec, query rules, rate limit, protocol refusal and wire, LAN rows and the Join page, Happy
Eyeballs, host flags, real dual-stack ENet and status sockets on `127.0.0.1` and `::1`, catalog); net harness step
`lan_discovery`, and the harness runs on both loopbacks in CI (`NET_HARNESS_ADDRESS`, a matrix; `::1` skipped with a
logged reason on a runner without it; `NET_HARNESS_PORT` moves it off 7777).
