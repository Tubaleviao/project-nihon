# Roadmap history — Phase 399

## Phase 399 — Workflow hygiene

Actions still on Node 20 (end-of-life); mutable action tags and no Dependabot; actionlint installed with `curl | bash`; no `permissions:` blocks; Godot downloaded without a cache or checksum. Review of 2026-12-22, issues #973.

- Bump actions and pin them by SHA, with Dependabot for actions; actionlint from a pinned release with a checksum; least-privilege `permissions:`; Godot cached and sha256-checked.

**Acceptance criteria**
- actionlint passes; every workflow has `permissions:`; a wrong Godot checksum fails the job.

**Done**
- Every action is on its current major (all run on Node 24) and pinned to a commit with its version in a comment.
  `.github/dependabot.yml` moves both weekly, in one pull request, for the workflows and the local action.
- `.github/actions/godot` is the one place that fetches Godot 4.7 and its export templates; 18 copies of the download went.
  It restores the archives from the cache and checks their sha256 on every run, a cache hit included. Only `main` saves
  the cache, so pull requests do not fill the repository's 10 GB with copies.
- `tools/fetch_verified.sh` downloads a file and fails, leaving nothing behind, when the checksum differs. actionlint
  comes through it from a pinned release.
- `ci.yml` and `perf.yml` got the `permissions:` block they lacked, read-only.
- `tools/check_workflows.sh` (CI, in the lint job, with a self-test) refuses a workflow without `permissions:`, an action
  that is not pinned to a commit, and a script piped from the network into a shell.
