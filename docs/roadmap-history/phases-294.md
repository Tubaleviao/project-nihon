# Roadmap history — Phase 294

## Phase 294 — Other players and creatures walk instead of jumping

Owner's playtest, 2026-11-20: another player moves in jumps, as if teleporting, instead of walking; creatures do the
same, less visibly because they are slower. Causes: a remote avatar's body is moved by `set_character_position`, which
snaps the root to each new state as it arrives, so the jitter buffer's sampled position
(`_sample_remote_state_at`) is not what is drawn; the body does not turn to face where it goes; and no walk or run
clip plays from the speed. Creature states arrive through `relay_creature_state` and are applied the same way.

- One remote-motion component for remote players and creatures: it keeps the host's last states (position, yaw,
  move state, server time), samples them each rendered frame at playback time (now minus the jitter buffer), and
  moves the body to the sample; it never snaps unless the gap is larger than a teleport distance set in the fabric
  (a respawn, a bed, a portal), when it snaps once.
- Past the newest state it extrapolates along the last velocity for at most one send interval, then holds.
- The body turns to its movement direction (or the host's yaw when sent) with a turn rate, not at once.
- The locomotion clip follows the sampled speed: idle, walk, run (thresholds from the fabric, the same ones the
  local player uses), and jump/fall from the move state, so feet move with the ground covered.
- The send rate and the jitter buffer length for players and creatures are fabric values, and a creature far from
  every player may be sent less often without breaking the motion.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the motion table (buffer length, teleport distance, extrapolation cap,
  turn rate, speed thresholds).
- Suite: states 100 ms apart, 1 m apart; a frame at every 16 ms between them draws the body at a position that moves
  forward every frame, never back, never more than 0.25 m per frame.
- Suite: a jump of more than the teleport distance snaps once and keeps interpolating afterwards.
- Suite: no state for 300 ms: the body moves on for at most one send interval, then stops.
- Suite: a remote body at walking speed plays `walk`, at running speed `run`, standing `idle`; it turns toward its
  movement with the turn rate.
- Suite: a creature driven by `relay_creature_state` uses the same component and passes the same frame test.
- Net harness step: two clients; one walks a straight line, the other's recorded positions of it have no step above
  the per-frame bound.

Done: the fabric's `RemoteMotion` world system (`fabric/gameplay/remote_motion.js`, `tools/check_remote_motion.js`)
holds the send intervals, buffers, extrapolation caps, teleport distance, turn rate and the walk/run thresholds, which
`Locomotion` now reads for the local player as well. One track, `src/networking/remote_motion.gd`, plays the host's
states back a buffer behind on a playback clock that only moves forward (it follows the measured gap between arrivals,
so a far body's sparser states stay smooth; a pause is not a gap), extrapolates at most `extrapolateMaxMs`, and
treats the carried distance as a correction that eases out (so a stop followed by the relay's keepalive never turns
the body round, and a creature the host stops sending eases back to its last state), and snaps once past
`teleportDistanceM` (100 m, validated against a 90 m/s flier over the relay's 750 ms far gap). Facing and the
locomotion speed come only from segments between two host states. Remote
avatars are driven every frame by `PeerWiring.tick_remote_avatars` (position, yaw at the turn rate, locomotion from
the played-back speed); client creatures by `CreatureSlice.tick_motion` (box and model, in an exact anchored frame).
The client used to report its body every 30 physics ticks (0.5 s) against a 100 ms buffer, so a remote body held and
then jumped; it now reports every `players.sendIntervalMs` (100 ms, buffered 200 ms since the host's relay flush is
also 100 ms; the crowd stress bots follow), an unchanged report only every 500 ms. A creature farther
than `farDistanceM` from every player is sent at most every `farSendIntervalMs`. The player relay carries positions
only (a fixed binary entry), so `fall` on a remote player is inferred from a steep, fast drop rather than a sent move
state; the track already takes an air flag for when the wire carries one. The harness has one client, so its step
`remote_walk_smooth` has the host walk a line and the client check its recorded avatar of it.
