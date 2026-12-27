# Phase 399 — Workflow hygiene

Actions still on Node 20 (end-of-life); mutable action tags and no Dependabot; actionlint installed with `curl | bash`; no `permissions:` blocks; Godot downloaded without a cache or checksum. Review of 2026-12-22, issues #973.

- Bump actions and pin them by SHA, with Dependabot for actions; actionlint from a pinned release with a checksum; least-privilege `permissions:`; Godot cached and sha256-checked.

**Acceptance criteria**
- actionlint passes; every workflow has `permissions:`; a wrong Godot checksum fails the job.
