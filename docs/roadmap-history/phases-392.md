# Roadmap history — Phase 392

## Phase 392 — A server list you can trust

Listings carry unsigned addresses, so a relay host can list itself for someone else's server and see or lag every joiner; and a malicious registry, or someone on its plaintext connection, can crowd a server out with junk entries carrying a higher sequence number. Review of 2026-12-22, issues #959, #966.

**Done (2026-12-22).** A server's signed entry names the address it is listed at (`nihon-entry-v2`). The registry refuses a heartbeat whose signed address is not its source, and gossip and the client drop an entry given anywhere else, so a relay that replays a server's entry and passes its status answers on is not listed. The host asks its registries which address they see it at and signs its machine's own address or the one most of them name; `--public-address` settles it. Registry entries and sequence numbers are per host key, and the client keeps the newest entry per key and address family from each registry and tries them in turn, so junk entries hide no server. Hosts, registries and clients must be updated together.

- A listing carries its address signed by the server's host key; sequence numbers are per key; the client checks the fingerprint it reaches against the listing.

**Acceptance criteria**
- Suite: a listing whose signature or key does not match is dropped; junk entries for another key cannot replace a server's entry.
