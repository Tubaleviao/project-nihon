# Roadmap history — Phase 286

## Phase 286 — Men and women who look different

Owner's playtest, 2026-11-19: male and female characters look the same. Every body uses one rig mesh
(`DEFAULT_RIG_KEYS`); the body id only picks texture sheets. `chibi_body_m/f` and `chibi_head_m/f` exist but only the
creation tests load them; the fabric presets differ only slightly (height 0.75 vs 0.8, shoulders 0.95 vs 1.0).

- The body type picks its own body and head meshes on the shared skeleton and clips: `models/characters/bodies/
  <id>.glb.raw` and `heads/<id>.glb.raw` are attached by `attach_rig` for the character's body and head ids, the
  single rig mesh staying as the fallback.
- The shapes differ in a way the stylised (chibi) look can carry, readable at gameplay distance: the male has
  broader shoulders, narrower hips, a thicker neck, a squarer jaw and a heavier brow; the female has narrower
  shoulders, wider hips, a narrower waist, a modest bust, a softer jaw and longer lashes. Non-sexualised, matching
  the game's style guide.
- The fabric presets widen the default proportion gap (shoulder and hip width, height) and the sliders keep
  working on both bodies. The clips stay shared; the walk can take a per-body
  hip-sway weight from the fabric.
- Placeholders for both bodies and heads are regenerated with those differences measurable. Art: assets A45.
- Equipment (Phase 153) still fits both bodies: socket positions come from each body's skeleton pose.

**Acceptance criteria**
- Suite: a male character attaches `chibi_body_m` and a female `chibi_body_f` (placeholders); the attached meshes
  differ; measured on the placeholders, the male's shoulder/hip width ratio is at least 15% above the female's.
- Suite: every equipment slot's socket exists on both bodies; a chestplate attaches on both.
- Character creation and playtest `create`/`character_sheet` steps pass; the doll renders each body.

**Done (placeholders).** `AvatarBuilder.rig_key` picks `models/characters/bodies/<body>.glb.raw` when the manifest
lists it (the single rig stays the fallback); that body has no head of its own, so `attach_head` puts
`heads/<head>.glb.raw` on the Head bone. Male: broad shoulders, narrow hips, thick neck, square jaw, heavy brow.
Female: narrow shoulders, wide hips, narrow waist, modest bust, soft jaw, lashes. Presets widened (male height 0.85,
shoulders 1.1; female height 0.75, shoulders 0.9, the slider bounds). The optional per-body walk hip-sway weight is
not done. The playtest `create`/`character_sheet` steps need a display and run in CI.
