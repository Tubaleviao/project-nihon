# Roadmap history — Phase 406

## Phase 406 — Bodies that move like bodies: natural animation for characters and creatures

**Owner approval before merge.** See the rule in [README.md](../roadmap/README.md). No agent merges the pull request of this
phase, whatever CI and review say.

The owner, 2026-12-30: most animations are clumsy and not natural. Logging, mining, attacking, being hit, jumping and the
rest should look, feel and respond better, for the character and for the creatures.

What was wrong, measured before the work with `tools/animation_contact_sheet.gd`:

- Clips were straight lines between a few poses: no wind-up, no follow-through, feet that slid, an off hand that let go of
  the haft.
- One clip was swapped for the next in one or two frames. A joint turned at up to 5,500 degrees a second when a runner
  stopped, turned or jumped, and a circling wolf popped 33 times in 3 seconds.
- There was no jump: a leaping character stood upright in the air. A landing froze a runner.
- A blow played a flinch that did not know where it came from.
- A creature between two bites stood frozen in the bite, and a host's turn was drawn in one frame.

**What was built**

- **Authored motion** (`tools/clip_motion.py`, `tools/motion_clips.py`): placeholder clips are written as beats on smooth
  curves, with feet and the off hand solved to where they belong. Every player, wolf, bird and serpent clip is redone, and
  there is a new `jump` clip.
- **The body layer** (`src/character/body_layer.gd`, mathematics in `body_motion.gd`): a skeleton modifier after the
  animation tree, on characters and creatures. It carries the drawn pose over a change of clip, throws the body the way a blow
  travels, leans it into speeding up and turning, takes landings in the knees, puts feet on uneven ground and draws block
  steps and snap turns over several frames.
- **Jumping:** a JUMP state, a landing scaled by its speed, and runners who land in stride. Another player's jump is
  recognised from its motion; nothing is added to the network.
- **The gait** follows the body's speed smoothly, and the walk and the run keep one stride between them.
- **Swings:** a standing swing goes on with the upper body when the player sets off. The struck body stops for the hit-stop
  with the striker, and a tool gives its blow back to the arms.
- **Creatures:** ready between bites, no steps between gaits, a tilt with the slope for those that run along the ground.
- **A review tool:** `tools/animation_contact_sheet.tscn` renders clips and scripted scenes and measures them. See
  [animation.md](../art/animation.md).

**Not part of this phase:** production clips are in the private art repository, which needs a `jump` clip too. Until then a
rig without one plays `fall`.

**Acceptance criteria**

These say when it is ready to show the owner. They do not allow a merge.

- `python3 tools/gen_placeholder_glb.py --check` passes: loops close, strikes peak at the impact, and no joint turns faster
  than 3,000 degrees a second about its parent. Regenerating the rigs changes no byte.
- Suite: the first frame after a cut is within 8 degrees of the pose before it, and the new pose is reached.
- Suite: a blow from any side carries the head the way it travels, on players and creatures, and a miss moves nobody.
- Suite: a leap goes through JUMP, FALL and LAND; a runner lands running; a bump and a climb are not jumps, for the local
  player and for others.
- Suite: every swing starts and ends in the guard, every work clip ends where it began, and the feet of a felling cut move
  less than 2 cm.
- Suite: a creature between bites is not in the bite, and its gait blend has no step.
- The headless suite is green on both boot paths, and the net harness and the playtest bot pass.
