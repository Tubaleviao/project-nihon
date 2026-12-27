# Roadmap history — Phase 311

## Phase 311 — E interacts with the world, and an E shows what it will touch

Owner's playtest, 2026-11-29: a station opens with U; E should be the one key to interact with the world, and the
player should see an "E" over whatever they can interact with. Today only picking up is on E (the `pick_up` action,
Phase 279). U opens the nearest station, or a nearer chest, door or bed; Shift+U picks a lock and Ctrl+U hits it
(`src/player/player_slice.gd` ~533–539). The only prompt is a cursor label for pickup, chop and carcass
(~1371–1392); stations, chests, doors and beds have none.

- One `interact` action on E (an input-map action that replaces Phase 279's `pick_up`; `pick_up_key_tests.gd`,
  the playtest's `_pick_loose` and every label that reads `pick_up` move to `interact`) does what the target offers: pick up a loose
  item, open a station's window, open a chest, open or close a door, use a bed. Shift+E picks a lock and Ctrl+E hits
  it. U is freed. Alt+E still opens the inventory; the equipment toggle stays on T.
- One target at a time: of the interactable things in reach, the one closest to the centre of the screen (the
  smallest angle from the camera's forward ray, among those in line of sight) is the target. E acts on that target
  and nothing else.
- An "E" key prompt is drawn over the target (the key's label from `InputLabels`, so a rebinding shows the new key),
  with the action's name under it ("Open", "Pick up", "Sleep"…, localized). Only the target shows a prompt.
- The tutorial and hints that name U name the `interact` action's key.

**Acceptance criteria**
- Suite: with a station, a chest and a loose item in reach, the target is the one with the smallest angle from the
  camera's forward ray; only it has a prompt; E acts on it; turning the camera moves the target.
- Suite: no `KEY_U` remains in the interaction handlers (a source audit); E in a focused text field does nothing;
  Alt+E opens the inventory and interacts with nothing.
- Suite: Shift+E on a locked chest emits the lock-pick intent and Ctrl+E the hit intent.
- Locale check: every prompt action name is in both locales. Playtest `craft` and `tutorial` steps use the action.

**Implemented** (`src/player/interact_target.gd`, `src/player/interact_input.gd`, tests in
`src/tests/suites/interact_key_tests.gd`, renamed from `pick_up_key_tests.gd`): the input action is `interact` (E;
`pick_up` is gone from `project.godot` and `InputLabels`). Each frame `InteractInput.refresh` gathers the loose
items, crafting stations, chests and doors within 3 m, and the target is the one with the smallest angle from the
camera's forward ray among those in line of sight (a loose item at the feet needs no ray). An `[E]` prompt with
"Pick up" or "Open" (`interact.*` keys, both locales) is drawn over the target alone. E acts on the target: loose
pick, station window, chest or door `use`; Shift+E sends `pick` and Ctrl+E `hit` for a chest or door. The intent
carries the target's `id`; `ChestSlice.resolve` takes it only when that lock exists and is in reach, else the
nearest. U is unbound (and free for hotbar boxes); the tutorial, `chest.none` and `chest.refused.locked` text read the
action's key. The playtest bot presses the `interact` key. Beds have no use action yet, so they are not
candidates.
