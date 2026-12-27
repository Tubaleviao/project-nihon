# Roadmap history — Phase 359

## Phase 359 — Research feedback beside the button, and no empty Requires line

Owner's playtest, 2026-12-17: when a research is started without its materials, the notice shows under the window's
title, far from the Research button; and the details show "Requires" (`ui.tech_requires`) even when the technology
requires nothing.

- The refusal notice (missing materials, and any other research refusal) shows next to the Research button, in pink
  (a `WindowStyle` colour for errors, not a literal colour in the window code), and clears when the selection
  changes or the research starts.
- The Requires line is not drawn at all when the technology has no required technologies and no materials (no
  label, no empty space).

**Acceptance criteria**
- Suite: a refused research puts the notice in the node beside the Research button, coloured with the error colour,
  and not under the title; selecting another technology clears it.
- Suite: a technology with no requirements has no Requires node; one with requirements shows it as before.

**Done (2026-12-18).** A refused research is kept as `UiWindows.tech_refusal` (`on_research_feedback`) and drawn by
`refresh_tech_detail` as `ResearchNotice` in an `HBoxContainer` (`ResearchRow`) beside the Research button, in
`WindowStyle.ERROR` (pink); the line under the title no longer carries refusals (a started research is still announced
there). Selecting another technology, a research that starts or closing the window clears it; the reason is kept as a key and rendered at draw time, and only for the technology on show (a listen host's remote peers are filtered as before). The Requires line (`TechRequires`) is
built only when the technology has required technologies; materials stay on the cost line. Checks: `tech tree` suite
(the notice's row, colour and clearing; no Requires node for a root technology, the same line as before for one with
prerequisites).
