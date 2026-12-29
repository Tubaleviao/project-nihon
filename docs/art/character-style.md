# Character style: the classic chibi player

Goal: the feel of the player characters of classic 2000s isometric MMOs, in this game's own art. No assets, sprites or
likenesses are taken from any other game: nothing is traced, copied or colour-picked, and no outfit or hair style of
another game is reproduced.

The rules below are numbers where they can be. The suite (`character_look_tests.gd`) reads the tables of this file and
measures the shipped meshes against them, so a table and the art cannot disagree.

## Decision: a 3D rig, not pre-rendered sprites

The character stays a 3D skinned rig (`characters/{bodies,heads,hair,beards}`, with `player_rig.glb.raw` as the
fallback). The camera rotates freely and flies, equipment, hair and the creation screen attach to rig bones (Phase 265),
and sprites in 8 directions would need every piece of equipment rendered in every direction and clip. So the look has to
come from three things: shape, shading and pose.

## Silhouette

A narrow top on a broad base. Slim chest, narrow waist and thin upper arms; wide trousers gathered at the ankle, large
rounded shoes, big gloves. Volumes are rounded: no boxes, and no flat face wider than a hand. Hair and shoes break the
outline, the torso does not.

## Measured shape

Widths and lengths are shares of the figure's height (soles to the top of the bare head), in the rest pose, for both bodies.

| Measure | Min | Max | What is measured |
|---|---|---|---|
| heads_tall | 3.4 | 3.9 | Figure over head, both with the hair of the first style of its gender |
| shoulder | 0.29 | 0.38 | Widest slice across chest and upper arms |
| waist | 0.16 | 0.22 | Narrowest slice of the torso above the belt |
| hip | 0.36 | 0.42 | Widest slice of the trousers |
| shoe_length | 0.24 | 0.30 | Toe to heel |
| shoe_width | 0.13 | 0.18 | Across the shoe |
| hand | 0.10 | 0.13 | The glove, front to back |
| waist_to_shoulder | 0.50 | 0.62 | Waist over shoulder |
| shoulder_to_hip | 0.72 | 0.98 | Shoulder over trousers: always under 1 |

The two bodies are told apart by the torso, not by the head. Both margins hold at once:

| Difference | At least | What is compared |
|---|---|---|
| shoulder_to_hip | 0.10 | The masculine ratio minus the feminine one |
| waist | 0.02 | The masculine waist minus the feminine one |

The bare head is 0.22 to 0.28 of the figure (`CharacterCreation.headRatio`, Phase 379). That size comes from `headScale`
in the fabric: the game scales the head mesh, with its hair and beard, so a head may be modelled at any size as long as it
stands on the Head joint.

## Clothes

Layers with visible edges, modelled and not painted: an open vest over a shirt, a wrapped belt with a buckle and a hanging
end, a pouch at the hip, a neckerchief, turned-up glove cuffs, a wrap at the ankle. Few hues, warm and slightly faded; one
accent (neckerchief, hem and buckle share it). Skin, hair and eyes keep the palette the player picked.

## Head and face

- A round skull that narrows to a jaw; the masculine jaw is squarer, the feminine chin smaller.
- Eyes sit in the lower half of the head, wide apart: a dark oval, the iris in the player's eye colour, one glint.
- Almost no nose and mouth: one small mark each. Brows carry the expression and take the hair colour.

## Hair

- A style is a close cap plus **5 to 20 large locks**, each a pointed volume. A main lock is at least a fifth of the head's
  width; nothing is modelled as strands.
- Locks fall over the forehead, and some break the outline of the head.
- **Three tones** of the player's hair colour: dark underneath and at the nape, middle, light on top.
- No scalp shows inside the hairline and no style floats: the surface under the hair is never more than 5 cm away (head
  mesh units, where the head is 40 cm tall).

## Shading

In `character_material.gdshader`, compiled in by the graphics option "Outlined characters" (`character_look`, on by
default) for bodies, hair, worn gear and held items. Creatures keep the plain material.

- **Three light steps**, from above: shade, lit and bright, with edges at 0.10 and 0.72 of the light's facing. The normal
  leans a quarter towards the sky first, so tops of volumes are the light side wherever the sun stands.
- No gloss. Metal keeps one hard-edged glint.
- **Outline**: plum brown (`#452b32`-like, never black), 1.5 pixels wide on the screen, never thinner than 3.5 mm nor
  thicker than 13 mm. It is an inverted hull (`character_outline.gdshader`), lit by the ambient light so that it does not
  glow at night.
- At night 8% of the colour stays, so that a figure separates from the ground.

## Stance

The weight is low. Feet are apart and knees bent in every standing clip.

- `idle` is relaxed: knees soft, hands loose, a slow breath.
- `idle_combat` is ready: deep knees, one foot forward, torso turned, the weapon held back. It holds for 6 seconds after a
  blow given or taken (`Locomotion.COMBAT_STANCE_S`), then blends back into `idle`.
- `walk` and `run` keep the hips below their standing height.
- A blow winds up away from the target and steps into it.

## Triangle budgets

Per mesh, public placeholders and production art alike. LOD 1 is drawn from 20 m; from 60 m a billboard replaces the body.

| Mesh | LOD 0 | LOD 1 | LOD 2 | LOD 3 |
|---|---|---|---|---|
| body | 3600 | 2000 | 1000 | 700 |
| head | 1200 | - | - | - |
| hair | 1600 | - | - | - |
| beard | 600 | - | - | - |

A LOD drops sides, rows and small parts (buckle, belt end). Torso, trousers, shoes and hands stay, so the outline is the
same: each LOD's bounds are within 4% of the figure's height of the full mesh's.

## Rig contract

The placeholder keeps every bone, socket and clip of the production rig (the placeholder rule in `assets/README.md`).
`tools/chibi_shapes.py` holds the shapes and `tools/gen_placeholder_glb.py` writes the files; `assets-prod/` follows with
the same bones and clips.

To see the result, `tools/character_contact_sheet.tscn` renders both bodies from every side, in the main poses, with gear,
by day and by night, and at the distance of the game's camera.
