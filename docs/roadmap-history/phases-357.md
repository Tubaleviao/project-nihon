# Roadmap history — Phase 357

## Phase 357 — A resource keeps its work: a half-chopped tree stays half chopped

Owner's playtest, 2026-12-17: stopping a chop halfway and starting again starts from zero. Work progress is held per
job (`src/world/work_marks.gd`), and the job ends when the player stops.

- The host keeps the work done on each target (tree, boulder, ore, dug cell), keyed by the target, not by the job or
  the player: starting again on the same target resumes from what is left, so stopping at half takes half the
  time. Another player who works the same target continues the same progress.
- The crack stage and shake (Phase 281 marks) show the kept progress when work resumes.
- Kept progress fades: after a set time untouched (a fabric value, minutes) it decays back to zero, and it is
  dropped when the target is gone or its chunk unloads, so the table stays bounded. Whether it survives a server
  restart is decided in the phase (default: no, it is not saved).
- The work time remaining is computed from the progress and the worker's current tool and skill, so a better tool
  finishes the rest faster.

**Acceptance criteria**
- Suite (host): work a tree to 50 %, stop, start again: the job completes after half the full time (within one tick);
  a second player resumes the first's progress; after the decay time it starts from zero; a felled tree leaves no
  entry; the table never grows past the targets in loaded chunks.
- Suite: the crack stage shown on resume matches the kept progress.
- Net harness step: client A chops to half, stops, chops again and the tree falls in half the time.

**Done (2026-12-17).** `WorkSession` keeps `{ target: { frac, at } }` (`_kept`, key = the target, never the worker; bounded
by `MAX_KEPT` = 256, oldest dropped; not saved). An unfinished session (release, retarget, hit, a claim out of reach)
banks its fraction; a start on the same target begins with the clock that far in at the new worker's own duration, so a
better tool finishes the rest faster. Decay is the fabric `WorkClips.keptDecaySeconds` (180 s). `WorkHost` prunes on every
start: decayed entries, a tree no longer standing, a block whose chunk left the streamed set. The worker is told the time
left (`work_started`), and the work mark carries the kept fraction (`work_mark_changed` / `work_mark_synced` gained
`done`, wire key `f`) so the crack stage and shake show it at once. Checks: `work marks (357)` (two tests), and the
`chop_in_reach` harness step (the client stops at half and the second answer is under 65 % of the first).
