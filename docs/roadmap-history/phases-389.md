# Roadmap history — Phase 389

## Phase 389 — Connection limits: handshake deadline, bounded dedup, one join

Packet dedup keys on the client-chosen type string before the handshake (unbounded memory); there is no handshake or join deadline (64 idle connections fill every slot); `server_relay` is on and `_rpc_c2h` has no role guard; repeated `join_intent` rebuilds a full snapshot, unthrottled. Review of 2026-12-22, issues #953, #958.

**Done (2026-12-22).** `src/networking/conn_gate.gd`: a connection has 20 s to prove its key and 10 minutes to enter the
world (the character screens included), or it is dropped; a receive channel exists only for the packet types the host
reads, and before the handshake only for the handshake's own. `server_relay` is off, `_rpc_c2h` is read by a host only,
a joined connection's second `join_intent` is ignored, and a negative or non-numeric sequence number is dropped. Keyed connections that have not joined may hold half the slots (at least 8, and on a small server at most all but one); past that the oldest that waited a minute go, from the address holding the most, and are told why. With the relay off, the host sends `peer_left` so the other clients remove a departed player (protocol 6).

- Dedup only known types, after the handshake, in a bounded map; a handshake/join deadline drops idle peers.
- `server_relay = false`; `_rpc_c2h` guards the role; one `join_intent` per connection.

**Acceptance criteria**
- Harness: 64 idle connections are dropped at the deadline and a real client then joins; junk type strings do not grow memory; a second `join_intent` is ignored.
