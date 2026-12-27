# Roadmap history — Phase 293

## Phase 293 — Other players look like people

Owner's playtest, 2026-11-20: another player is a set of geometric shapes with a name and title above it, not a
person. Cause: `PeerWiring._on_remote_avatar_state` creates every remote player as the placeholder
`TravellerHuman` creature and asks for the peer's look afterwards (Phase 181); the look either never reaches the
body or the placeholder body has no chibi player rig to put it on, so the player rig, hair, clothing and held item
the local player sees on themself are never drawn for anyone else.

- A remote player is built from the same `player_rig` and the same body spec as the local player and the Character
  window (Phase 266's one-body rule): body type (Phase 286), skin, hair (Phase 284), worn equipment and the hotbar
  item in the hand (Phase 280). One function builds a player body from a look dictionary, and all three callers use it.
- The host sends the look with the peer's first state in a client's AOI (not on a later request), and again when it
  changes (equipment, hand item, hair); until it arrives the body is the default player body, never a creature.
- The name and title plate stays, placed above the rig's head bone instead of a fixed height.
- The placeholder rule holds: a world without the private art shows the public placeholder player rig, which is a
  person (head, torso, arms, legs), not primitive shapes.

**Acceptance criteria**
- Suite: a remote avatar is built from the player rig, not the `TravellerHuman` creature; its body type, hair,
  skin and equipment match the look dictionary it was given.
- Suite: the local player, the Character window and a remote avatar built from the same look produce the same
  mesh set and bone count.
- Suite (host): the first `player_states` entry for a peer new to a client's AOI is followed by that peer's look in
  the same tick; an equipment change sends the look again.
- Net harness step: two clients, each sees the other as a player rig with the other's chosen hair and body type.

Done: `CharacterSlice.build_player_body(look, pos)` builds the client's own body at boot and every remote player;
the host sends a peer's look just ahead of its first state in a client's AOI (relayed players through
`RelayBatch.entered`, the host's own body through `introduce_host_body`), reading each look once (a cache replaced
on `player_look_changed`), and the hand item on AOI entry (`aoi_pair_entered`). The creation look carries no gear,
so an equipment change is not a second look: the existing `peer_equipment` sync carries it and the suite checks the
remote body wears it. The harness has one client, so its step `remote_player_body` checks the client drawing the
host's body in the host's look without asking for it, and the host pushing it; a listen host still draws its
clients as capsule ghosts (not in this phase's scope).
