# Roadmap history — Phase 400

## Phase 400 — Docs that match the repository

README Status still says "220+ phases"; #817 is open though Pages and Discussions are live; the perf baseline doc is stale; `package.json` says 0.0.1 instead of 0.4.0. Review of 2026-12-22, issues #974.

**Done (2026-12-22).** `package.json` and its lock say 0.4.0, and `tools/check_version.sh` (CI, and the release workflow's first job) fails when they differ from `project.godot`; CI and the release dry run of a pull request also fail when that version is older than the latest `v*` release tag (a tag's or a manual run skips that, so an older release can be rebuilt); a release PR's newer version passes, and the release fast path now accepts the two JSON version lines. The README Status and the playtest baseline's measured column are current. Pages and Discussions are live (the wiki answers 200, `PAGES_ENABLED` is true), so #817 closes.

- Update each; close #817; a check that `package.json` matches the latest release tag.

**Acceptance criteria**
- The version check passes in CI.
