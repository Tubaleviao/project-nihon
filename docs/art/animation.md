# Animation

How a body on screen gets its pose, and how to change it. Characters and creatures share all of it.

1. **Clips** hold the authored motion. The public ones are generated; production ones come from the private art pack, with
   the same names and bones.
2. **The state** (`src/character/locomotion.gd`) decides what the body does: idle, walk, run, jump, fall, land, attack,
   gesture, death. Creatures map their AI state onto the same states (`src/creature/creature_visuals.gd`).
3. **The animation tree** (`src/character/rig_tree.gd`) plays and blends the clips.
4. **The body layer** (`src/character/body_layer.gd`) changes the pose afterwards, for everything a clip cannot know: which
   clip came before, where a blow came from, how steep the ground is.

## The body layer

It only draws. It moves no body, sends nothing, and the host never reads it.

| Call | When |
|---|---|
| `cut(seconds)` | The clip changes. The drawn pose is carried over to the new one. `RigTree` calls it; lengths are in `RigTree.CUTS`. |
| `push(dir, strength)` | A blow lands. `dir` is the way it travels, in the world; 0.4 is a scratch and 1 a heavy blow. |
| `settle(strength)` | The body lands and runs on. |
| `step_over(metres)` | The body was moved up or down at once. |
| `turn_over(radians)` | The body was turned at once. |
| `plant(left, right)` | The ground under each foot, while the body stands. |
| `track(velocity, yaw, delta, slope)` | Every frame: leans, looks and tilts follow from it. |
| `still()` | The body was put somewhere else. Nothing carries over. |

Do not put a cross-fade of the tree under a cut. Godot blends each bone from its rest pose, so an arm raised more than half a
turn from it goes the wrong way round. `RigTree.travel_once` starts and leaves the Attack node without one for this reason.

## Writing a clip

`tools/motion_clips.py` has one function per move. A move is a list of beats: a time and the joints that matter at it. Joints
that a beat leaves out keep moving to their next beat. `HARD` marks a blow: the curve speeds up into it and stops dead.
`feet` and `grip` say where a foot stands and where the off hand holds the haft; the legs and arm are solved to them.

Give a strike a wind-up, a blow and a recovery, start it and end it in the guard, and keep the blow at the impact share the
fabric states. A loop must end in the pose it starts in.

A walk lasts 1.0 s and a run 0.6 s on every rig, and each names the ground one cycle covers: `stride_m` in the glTF extras of the
animation, in metres. `AssetOverlay` reads it when the rig loads and `RigTree` plays the clip as fast as the body needs to cover
its ground, so a planted foot stays where it was put. For that the foot must travel back at one speed, `stride_m` per cycle. Short
legs need long strides (`walk_short`, `run_short`), or they blur: keep it under about 3 cycles a second at 4.5 m/s. A gait that
names no `stride_m` is played as the 1.4 m and 3.0 m of the first rig, and its feet slide.

```bash
python3 tools/gen_placeholder_glb.py           # writes assets/models; the same input gives the same bytes
python3 tools/gen_placeholder_glb.py --check   # loops close, blows peak at the impact, no joint turns too fast
```

A new clip that the tree looks up is also needed in the art pack, and must have a fallback in `RigTree` until it is there.

## Looking at it

`tools/animation_contact_sheet.tscn` renders to files. It needs a display (`xvfb-run` works), opens no world and touches no
save.

```bash
# a clip as a strip of frames; the rig is m, f or a creature type
godot --path . --fixed-fps 60 res://tools/animation_contact_sheet.tscn -- --sheet-out /tmp/chop.png --sheet-rig m --sheet-clips chop,mine
# a scripted scene through the game's own bodies, one image per frame
godot --path . --fixed-fps 60 res://tools/animation_contact_sheet.tscn -- --live combo --sheet-dir /tmp/combo
godot --path . --fixed-fps 60 res://tools/animation_contact_sheet.tscn -- --live circle --sheet-rig GraywolfPack --sheet-dir /tmp/wolf
```

A live scene prints its fastest joint and its number of pops. A pop is a joint that turned faster than 2,400 degrees a second
in one frame. A hard blow reaches that for a frame or two; anything else that does is a cut without a fade or a bone going the
wrong way round.
