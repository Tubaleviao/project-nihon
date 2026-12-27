# Roadmap history — Phase 362

## Phase 362 — A progress bar for the research under way

Owner's playtest, 2026-12-17: while a technology is being researched, nothing in the technology window shows how
long is left.

**Reopened (2026-12-21).** The owner still sees only "Researching…". PR #911 was merged into Phase 359's branch
(`autopilot/1217-be9f55-research-fb`), not `main`, and that branch's squash (#915) left it out: `main` has no bar.
The client re-arms the deadline from now on `apply_statuses` (`technology_slice.gd`), so the host must send the
research's start (or deadline) for the bar to be right after a reconnect.
Done: a player's record keeps when a research ends (`TechnologySlice.ENDS_KEY`), so a reconnect or a reload resumes the
clock, and one that ended while the host was down is learned on load; the owner's client is sent the seconds left
instead (`wire_statuses`), as its clock may differ. `ui_windows.gd` `tick_research_progress` moves the bars in place
while the window is open. The look is issue #912.

- The technology window shows a progress bar for the research under way, with the time left formatted for the
  active locale, on the researching technology's details and on its node in the tree. It follows the host's research
  state (start time and duration), so it is right after reopening the window or reconnecting.
- When the research ends, the bar fills and the node shows as learned.

**Acceptance criteria**
- Suite: with a research started at t0 for d seconds, the bar reads (now − t0) / d, clamped; it is hidden when no
  research runs; reopening the window shows the same value.
- Locale check: the time-left text is a key with params in every locale.
- The look is a visual check, filed as an issue.
