# Roadmap history — Phase 313

## Phase 313 — One icon per skill: a unique skill wheel, details on right click

Supersedes parts of done phases, by the owner's decision: Phase 271's one node per skill and tier, its name label on
each node and its tier requires-lines; and Phase 272's page opening on selection. Their suite tests change with it.

Owner's playtest, 2026-11-29: the skill window shows the same skill several times. The wheel's data has one node per
skill per tier (`${skill}:${tier}` for five tiers, the `SKILL_TIERS.forEach` loop in
`fabric/gameplay/skill_wheel.js`), and the view labels each node with the skill's name only
(`src/ui/skill_wheel_view.gd` ~2–4, 76, 216), so each skill is five identical buttons. Per-skill icons exist
(`icons/skills/<Skill>.png.raw`, `src/ui/ui_icons.gd` ~6, 18). The skill page (Phase 272) opens on a left click, and
right mouse drag pans the canvas (`src/ui/zoom_canvas.gd` ~104).

- One node per skill on the wheel, an icon only, no name. Its tier is shown on the icon (a ring or pips), and the
  wheel keeps Phase 271's layout: shared skills in the centre, each skill toward its professions, the more advanced
  and unique ones further out. Lines join a skill to the skills it requires; what each tier unlocks moves to the
  skill's page.
- Every skill has its own icon, and no two skills share one. Missing icons get distinct placeholders (generated per
  skill: shape and colour from the skill's family); the production art is filed as a `project-nihon-assets` phase when this one starts.
- Right click on a skill (a press and release with no drag, so panning still works) opens its page (Phase 272): its
  name, tier, XP, what it unlocks. Hovering shows the name as a tooltip. A left click selects it.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; the validator rejects a wheel with two nodes for one skill and two skills
  with the same icon key.
- Suite: the wheel view builds exactly one button per skill, each with that skill's icon and no text label.
- Suite: every skill has an icon placeholder at its key, and the keys are unique.
- Suite: a right click without drag on a skill opens its page; a right drag pans and opens nothing.
