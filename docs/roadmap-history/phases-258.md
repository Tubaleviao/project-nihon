# Roadmap history — Phase 258

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 258 — The public wiki and the community channels ✅ Done

`npm run generate` writes `wiki/` from the fabric on every merge and nobody can read it without a
clone; "Public wiki deployment" has been in the Deferred list since Phase 9. The constitution's
`CommunityOwnsTheFuture` says decisions are proposed publicly and ratified by contributor consensus,
and the repository has no Discussions and no place a proposal could be made. This phase comes after
Phases 252 and 255 because a wiki and a forum for a project nobody may legally fork or download
would be empty.

- A GitHub Pages workflow (`pages.yml`) builds `wiki/` with VitePress (or the static generator
  Newel's wiki generator targets) on every push to `main` and deploys it; the bible is linked from it.
- The README links the wiki and the Discussions, and `CONTRIBUTING.md` says where proposals go.
- Enabling Discussions and Pages are repository settings: filed as a GitHub issue for the owner, the
  number recorded here.

**Acceptance criteria**
- `pages.yml` builds the site in CI on pull requests touching `wiki/`, `fabric/` or the workflow,
  and fails on a broken internal link (the generator's link check, or `lychee` over the output).
- A GitHub issue asks the owner to enable Pages and Discussions; this phase records its number (issue #817).
- After the issue closes, the README's wiki link returns 200 from a CI step on `main`.

**Status (2026-12-06):** `site/build.mjs` renders `wiki/` and `bible/` with `marked` into `site-dist/` and fails on a broken internal link. VitePress was rejected: its Vue template parser fails on `<Type>`-style text in `wiki/entities/aethermitebow.md`. `pages.yml` builds the site on pull requests and deploys it on `main` only once the `PAGES_ENABLED` variable is `true`, so `main` stays green until the owner enables Pages and Discussions (issue #817). The third criterion is met when that issue closes.
