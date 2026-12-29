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

## Two states: nothing equipped, and clothes on

- **Plain.** With nothing equipped the character has a white shirt and shorts on, and nothing else: bare arms, legs, hands
  and feet. No belt, no trim, no pattern. It is the canvas that everything worn is seen against.
- **Dressed.** Clothes are an outfit: while an item with one is worn (`outfit` in the fabric; today the Novice Tunic) the body
  is drawn as `models/characters/outfits/<outfit>_<body>.glb.raw` in place of the plain one.

## Silhouette

Plain, the figure is slight: a loose shirt, short legs, small bare feet. Dressed, it is a narrow top on a broad base: slim
chest, narrow waist and thin upper arms; wide trousers gathered at the ankle, large rounded shoes, big gloves. Volumes are
rounded: no boxes, and no flat face wider than a hand. The hair breaks the outline, the torso does not.

## Measured shape

Widths and lengths are shares of the figure's height (soles to the top of the bare head), in the rest pose, for both bodies.

| Measure | Plain min | Plain max | Dressed min | Dressed max | What is measured |
|---|---|---|---|---|---|
| heads_tall | 3.4 | 3.9 | 3.4 | 3.9 | Figure over head, both with the hair of the first style of its gender |
| shoulder | 0.29 | 0.38 | 0.29 | 0.38 | Widest slice across chest and upper arms |
| waist | 0.16 | 0.22 | 0.16 | 0.22 | Narrowest slice of the torso above the belt |
| hip | 0.26 | 0.34 | 0.36 | 0.42 | Widest slice of the shorts or trousers |
| shoe_length | 0.18 | 0.24 | 0.24 | 0.30 | Toe to heel, foot or shoe |
| shoe_width | 0.08 | 0.12 | 0.13 | 0.18 | Across the foot or shoe |
| hand | 0.07 | 0.10 | 0.10 | 0.13 | The hand or glove, front to back |
| waist_to_shoulder | 0.50 | 0.66 | 0.50 | 0.62 | Waist over shoulder |
| shoulder_to_hip | 0.95 | 1.35 | 0.72 | 0.98 | Shoulder over hip: over trousers always under 1 |

The two bodies are told apart by the torso, not by the head. Both margins hold at once, plain and
dressed:

| Difference | At least | What is compared |
|---|---|---|
| shoulder_to_hip | 0.10 | The masculine ratio minus the feminine one |
| waist | 0.02 | The masculine waist minus the feminine one |

The bare head is 0.22 to 0.28 of the figure (`CharacterCreation.headRatio`, Phase 379). That size comes from `headScale`
in the fabric: the game scales the head mesh, with its hair and beard, so a head may be modelled at any size as long as it
stands on the Head joint.

## Clothes

The outfit "novice". Layers with visible edges, modelled and not painted: an open vest over a shirt, a wrapped belt with a
buckle and a hanging end, a pouch at the hip, a neckerchief, turned-up glove cuffs, a wrap at the ankle. Few hues, warm and
slightly faded; one accent (neckerchief, hem and buckle share it).

## Head and face

- A round skull that narrows to a jaw; the masculine jaw is squarer, the feminine chin smaller.
- Eyes as in anime, half closed and never staring: an opening at most 0.65 as high as it is wide, under a flat heavy upper lid
  drawn on past the outer corner. The iris is taller than the opening, so the lid cuts it; it is dark under the lid and light
  below, with one large glint and one small. White shows only beside the iris.
- Six eye styles, each with brows of its own, for either gender (`CharacterCreation.eyeStyles`). Her brows are thinner in every style.
- Almost no nose and mouth: one small mark each. Brows take the hair colour.
- The player picks the colours of hair, skin and eyes (`CharacterCreation.hairColors`, `skinColors`, `eyeColors`).

| Eyes | What tells them apart |
|---|---|
| calm | Half closed under a flat lid and a straight low brow; his until he picks |
| bright | Rounder and more open, with lashes under a high arched brow; hers until she picks |
| sharp | Long and narrow, rising outward, the brow drawn down to the nose |
| gentle | The outer corner hangs, and so does the brow |
| sleepy | A lid that has almost fallen, with its fold above it |
| cat | A wide iris with a slit, the corners drawn to a point |

## Hair

- **Every style has an outline of its own.** Two styles of one gender share at most 0.76 of their shadow, seen from the front
  and from the side together. A new style needs a shape no other has, not another fringe on the same round head.
- A style is a close thin cap plus **5 to 24 large locks**, each a four-sided blade with a ridge that ends in a point or a blunt
  cut. A main lock is at least a fifth of the head's width; nothing is modelled as strands, and nothing is a smooth ball.
- Locks leave the head: spikes, tails, a plait, kicked-out ends.

| Style | What tells it apart |
|---|---|
| crop | Short and choppy, a saw's edge on top blown to one side |
| spiky | A crown of long blades on every side |
| swept | Combed straight back off a bare forehead, long behind |
| mop | A shaggy mane to the shoulders, every end kicked outward |
| topknot | Drawn tight to a high knot, its tail falling behind |
| mohawk | Shaved sides and one tall fin |
| bob | A straight fringe and sides cut to a corner at the jaw |
| long | Straight to the waist, parted off a clear forehead |
| twintails | Two tails tied high that swing out wide |
| ponytail | One great tail off the crown, the fringe thrown to one side |
| bun | Two knots like a cat's ears, long thin locks by the cheeks |
| braid | A thick plait over one shoulder to the waist |

- **Three tones** of the player's hair colour: dark underneath and at the nape, middle, light on top.
- No scalp shows inside the hairline and no style floats: the surface under the hair is never more than 5 cm away (head
  mesh units, where the head is 40 cm tall), nor less than 2 mm: closer, the skull's edges show through as pale lines.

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
| body | 2400 | 1400 | 800 | 600 |
| outfit | 3600 | 2000 | 1000 | 700 |
| head | 500 | - | - | - |
| eyes | 800 | - | - | - |
| hair | 1600 | - | - | - |
| beard | 600 | - | - | - |

An outfit's mesh holds the whole body, and is drawn instead of the plain one. A LOD drops sides, rows and small parts (toes,
buckle, belt end). Torso, legs, feet and hands stay, so the outline is the same: each LOD's bounds are within 4% of the figure's height of the full mesh's.

## Rig contract

The placeholder keeps every bone, socket and clip of the production rig (the placeholder rule in `assets/README.md`).
`tools/chibi_shapes.py` holds the shapes and `tools/gen_placeholder_glb.py` writes the files; `assets-prod/` follows with
the same bones and clips.

To see the result, `tools/character_contact_sheet.tscn` renders both bodies from every side, in the main poses, with gear,
by day and by night, and at the distance of the game's camera.
