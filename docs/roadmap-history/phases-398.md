# Roadmap history — Phase 398

## Phase 398 — Native edge cases, proven or closed

Unproven: a bad cache entry can free physics shapes off the main thread; an unbounded buffer can come from a damaged save; fused multiply-adds on arm64 may break bit-parity. Review of 2026-12-22, issues #972.

**Done (2026-12-22).** Shapes: real. A cached chunk entry with a bad part after a good one made shapes on the worker and freed them there; `DiskChunkCache.decode` now checks everything, the heightmap's size included, before it makes the first shape. Buffers: real. An edit's height from a save (or a host's manifest) was never bounded, and the smooth mesher samples a column over its whole span; edits outside -100 m to 10,000 m are dropped with a warning, old bare heights and a packet's edit span too (chunk records and cache entries already had caps). Fused multiply-adds: ruled out on what ships. No arm64 library is built, so arm64 runs the GDScript reference; `-ffp-contract=off` closes the risk at the build, the reason is recorded in `native/README.md`, and a test fails if an arm64 library is listed without a parity job.

- Each is proven with a test or ruled out with a recorded reason; shape frees deferred to the main thread; buffer sizes from saves capped; `-ffp-contract=off` for the native build.

**Acceptance criteria**
- Suite: a corrupt cache entry and an oversized save buffer are refused; an arm64 CI parity check (or recorded reason).
