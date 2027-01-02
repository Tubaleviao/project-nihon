# Roadmap history — Phase 405

## Phase 405 — A character drawn like the classics: silhouette, face, clothes and stance

**Model: Opus.** The work is judgement on a look, so an Opus session does it itself and does not hand it to a smaller model.

**Owner approval before merge.** See the rule in [README.md](../roadmap/README.md). No agent merges any pull request of this phase, in
this repository or in the art repository, whatever CI and review say.

Owner's playtest, 2026-12-29: the player's character still does not look like a Ragnarok Online character. Phase 266 set the
direction and Phase 379 made the head smaller; the head is no longer the main difference. The owner's reference is a
[200 × 200 sprite](https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcT2XkBWFnjOWTWFxoPlqGrPcFUzLT2zrkgY7caYomiNwQ&s=10).
What it shows, for when the link is gone:

- About three and a half heads tall. A slim chest and narrow waist, thin upper arms, and the weight low: wide baggy trousers
  gathered at the ankle and large rounded shoes. The outline is a narrow top on a broad base.
- Hair in a few large pointed locks that break the outline of the head, falling over the forehead and one eye, in three
  tones.
- A small face: eyes set low and wide, almost no nose or mouth.
- Clothes in layers with visible edges: vest over shirt, wrapped belt, a pouch at the hip, big gloves. Few hues, warm and
  slightly faded.
- Light painted in steps, from above, with dark coloured outlines (deep brown or plum, not black).
- A stance with weight in it: knees bent, feet apart, torso turned, weapon held back.

What the game has instead: body, head and hair made of plain boxes, clothes painted flat on the body sheet, an upright
idle, and no toon steps or outline in `character_material.gdshader`, although `docs/art/character-style.md` calls for them.

The reference gives the feel only. The art is this game's own: nothing is traced, copied or colour-picked from it, no outfit
or hair style of that game is reproduced, and the image is not committed.

**Built (2026-12-29).** The rules are in `docs/art/character-style.md`, with tables the suite reads and measures the
meshes against (`character_look_tests.gd`).

- **Shapes** (`tools/chibi_shapes.py`, written by `tools/gen_placeholder_glb.py`): two rounded bodies with vest, shirt, belt,
  pouch, neckerchief, gloves, baggy trousers and large shoes as geometry; two heads; twelve hair styles from large locks; a
  short beard. LOD 1 to 3 of each body; the game now draws LOD 1 from 20 m (`rig_lod.gd`). `CHIBI_RANGE` is unchanged.
- **Colour** comes from vertex colours whose alpha says what a vertex is (skin, a tone of the hair, the iris, cloth), so the
  placeholders need no painted sheet. Held and worn items are drawn in their own colours too (#1065).
- **Shading:** three light steps and a plum outline for bodies, hair, worn gear and held items, behind the graphics option
  "Outlined characters". Creatures keep the plain material.
- **Stance:** relaxed idle, `idle_combat` (new clip, held for 6 s after a blow given or taken), low walk and run, blows that wind up
  away from the target and step in. `bow`, `kneel` and `dissect` leaned backwards; they lean forward now, and no clip sinks into the ground.
- **What attaches:** helmet, cape, chestplate and shield were never visible on a rig body, because they hung on the
  procedural skeleton that a rig hides. `worn_gear.gd` draws them on the rig's own bones, fitted to the wearer, in the world and on the doll.
- **Creation screen and doll** showed the character's back, small and low in the frame; they start facing the player and fill it.
- **To look at it:** `tools/character_contact_sheet.tscn`.
- **Production art:** Phase A86 of the art repository. Until it ships, a build with the art pack shows the old body, with the
  new shading, worn gear and item colours.

**After the owner's first review (2026-12-29).** The owner asked for less open eyes, hair styles that differ more and are less
round, a very simple look without equipment, and a choice of skin and eye colour.

- **Eyes** as in anime: half closed under a flat heavy lid that cuts the iris (`chibi_shapes._eye`). The suite measures it.
- **Hair:** the twelve styles are redrawn from ridged blades, each with an outline of its own. The suite compares their shadows:
  two styles of a gender share at most 0.76 (the first version reached 0.84). The icons of the picker are drawn from the same meshes.
- **Nothing equipped:** a white shirt and shorts, hands and feet bare. The clothes of the first version are the outfit `novice`, which the
  body is drawn in while a Novice Tunic is worn (`outfit` on the item, `rig_lod.gd`). Armour goes over the shirt and shorts.
- **Skin and eye colours:** twelve each (`CharacterCreation.skinColors`, `eyeColors`), picked on the creation screen, checked by the
  host, saved with the character and seen by others. A character made earlier has the default ones, and there is no way to
  change them later.

**After the second review (2026-12-29).** The owner asked for eye styles to pick from, and saw pale lines on the back of the
mohawk's head.

- **Eye styles:** six, each with its own brows, for either gender (`CharacterCreation.eyeStyles`): calm, bright, sharp, gentle, sleepy and
  cat. Eyes are a mesh of their own on the head bone (`models/characters/eyes/<eyes>_<head>.glb.raw`), picked by icon on the creation
  screen, checked by the host, saved and seen by others like the hair. A character made earlier has its gender's first ones.
  A pack whose head has a face of its own shows that face, whatever the style, until it ships eyes too (Phase A86).
- **Mohawk:** the shaved sides lay so close to the skull that its edges came through. They are thicker, and the suite now
  checks the skull's edges, not only the middle of its triangles, with 2 mm to spare.

## Tasks

- **Style document first.** `docs/art/character-style.md` gets the points above as measurable rules: heads tall, waist to hip
  to shoulder widths, shoe and hand size, lock count and size, tone steps, outline width and colour. The character stays a 3D
  rig (the camera turns freely, and gear and hair attach to bones); the look has to come from shape, shading and pose.
- **Body.** Both bodies are remodelled with rounded low-poly volumes in place of boxes: shaped torso, baggy trousers, big
  shoes, gloves or large hands. The novice clothes become geometry with edges (vest, belt, pouch). Same bones, sockets and
  clips, within the triangle budget, with LOD meshes that keep the outline.
- **Head, face and hair.** A rounded head with a jaw, eyes placed low, and the twelve hair styles rebuilt from large locks. The
  `CHIBI_RANGE` in the fabric changes only if the new rules need it.
- **Shading.** Two or three light steps and a coloured outline in the character material, for the body, hair and worn gear,
  readable at the default camera, at night and at LOD distance. It stays inside the frame budget and has an off switch in the
  graphics settings.
- **Stance.** A combat idle with bent knees and turned torso, a relaxed idle, and walk and run cycles that keep the weight low.
- **Everything that attaches follows:** helmets, held items, capes, beards, the creation screen, the Character window doll and
  other players.
- **Placeholders and production art.** This repository gets the rig as generated placeholders. The art repository gets the
  production version, in a phase filed there as part of this work, because the art pack replaces the placeholders in a build
  that has it.

## What the owner is given to decide

- The pull request is a draft with the labels `human-verification` and `autopilot-stuck`, set when it is opened
  (`gh pr create --draft --label human-verification --label autopilot-stuck`): GitHub refuses to merge a draft, and the
  autopilot driver skips that label. The art repository has no `human-verification` label yet: create it there first, or the
  command fails.
- A contact sheet, before and after, of both genders: front, side, back and three-quarter views, the idle, walk, run and attack
  poses, three hair styles, with and without gear, and the in-game view at the default camera distance by day and night. The
  one with placeholders goes on this repository's pull request; one with production art only on the art repository's, which is
  private.
- The command that starts the game on the branch, with and without the art pack.
- The owner answers on the pull request. Changes asked for are made on the same branch, with a new contact sheet. When the owner
  approves, the owner merges it or says in so many words that an agent may; the placeholders go first, then the production art.

**Acceptance criteria**

These say when it is ready to show the owner. They do not allow a merge.

- `npm run validate` and `npm run check-drift` pass; every bone, socket and clip of the present rig exists in the new one (the
  placeholder rule).
- Suite: both bodies measure inside the style document's ranges (heads tall, waist, hip, shoulder and shoe widths) and differ
  from each other by at least the document's margin.
- Suite: every hair style, helmet and beard sits on the new head with no gap and no scalp showing; held items meet the hand in
  every clip.
- Suite: triangle counts are within budget at every LOD, and the outline and light steps are off when the setting is off.
- Playtest bot: `create`, `character_sheet`, `walk` and `fight` pass, and the frame budget holds.
- The headless suite is green on both boot paths, and the contact sheet is on the pull request.
