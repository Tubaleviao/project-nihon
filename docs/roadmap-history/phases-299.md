# Roadmap history — Phase 299

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 299 — Many registries: signed entries, gossip and no single owner ✅ Done

Needs Phase 298 and Phase 227 (the key algorithm). The list should survive any one registry going away
and be hard to fake, in keeping with an open-source game anyone can host.

- **Host key.** Every host gets its own signing key and a world id, as Phase 228 specifies (`user://` for a
  listen host, the save folder for a dedicated server); this phase brings that part of 228 forward, and 228
  reuses it. Needs Phase 227's algorithm decision first (design-only, a fabric PR): a key
  minted with a stand-in algorithm would have to be replaced when 228 lands, and every recent server would
  then trip the changed-key warning below.
- **Signed entries.** A heartbeat carries the entry signed by the host key with a sequence number. Registries
  store and pass on the signed entry; a client verifies the signature and shows the key's short fingerprint.
  The entry does not carry the host's address (a host behind NAT does not know it), so a copied entry could be
  announced from another machine. To close that, the status query carries a random nonce and a host with a key
  signs `status | nonce | key fingerprint` in its answer: a registry's back-probe and the client's own status
  query both check that the address answers for the entry's key, and an address that cannot is not listed.
  The signature counts toward the status answer's size cap and the query's padding. Phase 227 sized it
  (`PlayerKeyIdentity.statusAnswer`): a signed answer keeps 32 bytes of the world name (the full name is in the
  signed entry), a one-byte algorithm tag and a 16-byte nonce (the query's u32 nonce is too short to sign: answers
  could be harvested and replayed from another address), which leaves 92 bytes, room for the 64-byte Ed25519
  signature; `tools/check_portability.js` fails if `ANSWER_SIZE` or the layout changes under it.
  Recent servers remember the fingerprint, and a known address that later answers with another key is shown
  with a warning instead of joined silently.
- **Many registries.** A server heartbeats to every registry in its list; a client queries all of them and
  merges by host key, keeping the highest sequence number.
- **Gossip.** Registries exchange their signed entries with the other registries they know every few minutes
  (bounded batch, rate-limited), and each back-probes an entry before listing it, so a server announced to one
  registry appears on the others and a dead registry loses nothing.
- **Fallback.** If no registry answers, the client shows its cached list and the LAN list; if a public server
  is configured with a `--peer-list` it can also answer list queries for the servers it has seen, so the list
  can be bootstrapped from any known server.
- A full DHT (as BitTorrent's) was considered and not adopted: it needs bootstrap nodes anyway, is harder to
  protect from fake entries, and the server count does not need it.

**Acceptance criteria**
- Suite: a valid signed entry verifies; an entry with a changed field, another key's signature or a lower
  sequence number is rejected.
- Suite: a registry back-probe and a client status query reject an address whose status answer is unsigned,
  signed over another nonce, or signed by a key other than the entry's (a copied entry replayed from another
  host).
- Suite: merging two registry answers keeps one entry per host key, the highest sequence.
- Suite: a recent server whose key changed is flagged; the warning key exists in both locales.
- Net harness: two registries and one `--public` host announced to only the first; within two gossip rounds
  the second lists it; the first registry stops and the client still lists the host from the second.
- Net harness: a client with every registry down shows the cached list and joins from it.

**Done (2026-12-12).** Ed25519 and SHA-512 are in `src/networking/ed25519_signature.gd` (a TweetNaCl port checked against the
RFC 8032 and FIPS 180 vectors, refusing S ≥ L) and natively in `NativeEd25519` (`native/src/native_ed25519.cpp`, with a
parity test). `src/networking/host_key.gd` makes the host's key and world id once (`host_key.json`, owner-only, beside
the DTLS certificate: the save folder of a dedicated server, `user://` for a listen host), reads it back after that and
replaces a broken one with a logged warning; Phase 228 reuses it. The status wire is format 2 (`PROTOCOL_VERSION` 3):
the query carries a 16-byte nonce, and the answer keeps the layout `PlayerKeyIdentity.statusAnswer` pins (version
1 + 32, name 1 + 32, tag 1, 12 nonce bytes, a 64-byte signature over `nihon-status-v1|` · the answer · the host's
fingerprint). The status port signs at most 200 answers a second, 2 on the GDScript reference; past that it answers
unsigned. `ServerProbe` takes the key an answer must be signed by and reports `verified`. A heartbeat is the host's
signed entry (`RegistryWire.signed_entry`: key, world id, a sequence number from the Unix time in ms that only grows,
ports, full name, region, protocol, cap). The registry refuses a bad signature or a sequence number no newer than
the one it holds, and lists an entry only once a back-probe comes back signed by the entry's key. Gossip
(`--registries` and `--gossip-s` on a registry, every 180 s by default) pushes the listed entries 64 at a time,
4 pushes per source a minute. They are verified on a budget and back-probed before listing; a gossiped entry is
re-probed every interval, refreshed only by a newer sequence number and dropped after 10 min without one or at an
unanswered probe. Gossip never replaces another key's entry. The client merges all registry answers by host key
(`RegistryWire.merge_lists`: highest sequence; up to 4 addresses, the most reported first). It checks each entry's
signature, asks the entry's addresses in turn for a signed answer and shows a row only for a verified entry, with
the key's short fingerprint (`menu.public.col_key`). The cache stores the signed entries, so with every registry down
the cached list still verifies and joins (`menu.public.error_fetch`). `--peer-list` on a dedicated server runs a
registry on its TCP game port that gossips with its registries. The host's hello names its key; a recent server
remembers it after a join, and an address that later does not answer for it shows `menu.join.key_changed` in place
of its ping. Suite: `registry_signing_tests.gd` (vectors, host key, signed entries, status answers over real
sockets, merge, recent key, gossip between two loopback registries, flags) and the updated `registry_tests.gd`.
`tools/registry_harness.sh` adds a second registry the hosts never announce to. It must list them within two gossip
rounds and keep Beta for a `--menu-public-find` client once the first stops. With both registries down, a
`--menu-public-cached` client must join Beta from its cached list.

**Review fixes (2026-12-12).** A context-free review found these, all fixed in the same PR:
- The client merge (`RegistryWire.merge_lists`) keeps up to `MAX_CANDIDATES` other signed entries per key. When the
  highest-sequence entry fails its signature, `PublicServers.fall_back` checks the next one, so a registry that pairs
  a real key with a huge sequence and a junk signature cannot hide the host. One answer adds at most
  `MAX_IPS_PER_LIST` addresses per key, and keys are taken from the answers round robin, so one registry's junk
  addresses or throwaway keys cannot crowd out another's.
- Gossip is push-pull. A `gossip_ok` reply carries a batch of the receiver's listed entries, so a `--peer-list`
  server that no registry names still fills. Only a configured peer's push is queued. Anyone else gets the pull but
  adds nothing, so a stranger cannot fill the pending table or make the registry probe addresses of its choosing.
- A status query asks for a signature (`ServerStatus.SIGN_FLAG_AT`) only when the asker knows the key to expect.
  LAN discovery and the join's status query cost the host no signature.
  - A keyed probe stays open until a verified answer arrives, so a raced unsigned datagram cannot suppress the real
    one.
  - A recent server is flagged only for an answer signed by another key, not for an unsigned one.
  - On the GDScript reference, the public tab keeps 4 queries in flight.
- A join from a public row expects the row's key. A hello that names another key ends the join with
  `menu.join.fail_host_key`.
- With every registry down, the cached list's servers are asked again on each refresh.
- An unreadable `host_key.json` is moved aside to `host_key.json.bad-<time>` instead of being overwritten.
- The join's key-memory handler goes through `connect_bus`, so it is unwired with its root.
- `ed25519.gd` was renamed to `ed25519_signature.gd`, because the suite refuses source names that end in a digit.
- Not changed, recorded as design limits:
  - The status signature does not bind the address. The relay case is caught at join by the hello key check; binding
    DTLS to the host key is Phase 228.
  - Status answers carry 32 bytes of the world name, so LAN rows show a shortened name.
