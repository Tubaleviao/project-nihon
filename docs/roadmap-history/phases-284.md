# Roadmap history — Phase 284

## Phase 284 — Hair that sits on the head

Owner's playtest, 2026-11-19: hair looks like it floats above the head. Hair meshes are parented to a
`BoneAttachment3D` on the `Head` bone at the bone origin with no fit (`avatar_builder.gd` ~44–70), so the fit
depends on each glb's origin matching the head, and the head size differs by body and proportion sliders.

- Each head mesh carries a `hair_anchor` node (scalp top) and each hair mesh a matching `anchor` node; the builder
  places the hair so the two coincide. Missing nodes fall back to today's placement.
- The hair is scaled with the head when proportion sliders change head size, so a bigger head does not poke
  through or leave a gap.
- A suite check measures the gap between each hair's inner surface and the head's scalp for every hair × head
  pair and fails above 1 cm (or any head vertex outside the hair's inner shell in its covered region, above 0.5 cm).
- Placeholders for heads and hair gain the anchor nodes. Art: assets A43 rebuilds hair to the scalp.

**Acceptance criteria**
- Suite: for every hair id and head id (placeholders), anchors coincide after attach (≤ 1 mm); the measured
  scalp gap is ≤ 1 cm; with head scale 1.2 the gap stays ≤ 1 cm.
- Suite: a hair glb without an `anchor` node attaches as before (no crash, logged once).
- Character creation tests (Phase 180/181) still pass.

**Done (placeholders).** The chibi heads and bodies carry `hair_anchor` (scalp top, under the Head bone) and every
hair mesh an `anchor`; `AvatarBuilder.attach_hair` fits by them (`fit_transform`) when the rig scene has a head
anchor and keeps the old placement otherwise (logged once per style). The hair sits on the Head bone attachment,
so it grows with a scaled head. The default `player_rig` has no head anchor until the art of assets A43 lands.
