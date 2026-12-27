# Phase 246 — The regional bake: 2 m erosion detail in 4 km regions

The planet bake decides the large shapes. Carved ridges, gullies and sediment fans need erosion at
metres, which a whole planet cannot afford (about 250 TB at 2 m).

- The planet is split into fixed 4 km regions. A region is baked at 2 m cells when a body comes near
  it: the region it is in, then its neighbours along the body's heading. The planet bake is the input
  (heights, river paths), and regions overlap by a margin blended across, so borders do not show.
- Native and fixed-point, so the host and every client bake the same region from the same seed
  without sending terrain. A client too slow to keep up asks the host for the baked region
  (compressed heights, a few MB).
- Baked regions are kept on disk (host: next to the region store; client: in the Phase 244 cache), so
  a region is baked once per machine.
- Heights from the regional bake replace the detail noise inside baked regions. Before a region is
  baked, a chunk there is not built from noise: it waits, and the region is queued ahead of the body.
  Recorded chunks keep their records (the stable-world rule). Bump `WORLDGEN_VERSION`.

**Acceptance criteria**
- A suite test bakes the same region twice, with 1 and with 8 threads, and gets identical bytes.
- A suite test bakes two neighbouring regions and finds heights along the shared border equal within
  one height step.
- A suite test: a region's baked rivers follow the planet bake's paths within one 2 km cell.
- A net harness step: a client bakes a region, the host bakes it too, and their hashes match. A client
  started with `--no-regional-bake` receives it from the host.
- The playtest `flight` step meets its budgets with the regional bake on (the bake runs ahead of the
  body).
