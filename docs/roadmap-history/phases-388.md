# Roadmap history — Phase 388

## Phase 388 — Native and GDScript terrain agree, and late terrain records rebuild

For seeds ≥ 2³¹ the native builder offsets detail noise by the 64-bit seed while GDScript uses FastNoiseLite's 32-bit seed: beyond about 65 km the mesh and `get_height_at` differ by up to 5 m (half of fresh `--server` worlds). A generation record that arrives mid-build never rebuilds its chunk, and the native builder memoizes the planet size at startup. Review of 2026-12-22, issues #952, #960.

**Done.** The native chunk builder offsets the detail noise's far cells by the noise object's own 32-bit seed, as `TerrainSlice.detail_of` does, instead of the raw 64-bit world seed (native version 16; `WORLDGEN_VERSION` 20, because unrecorded land beyond about 65 km changes for a seed at or past 2³¹; recorded chunks keep their record). Ground records a snapshot brings or drops go through `chunk_build_queue.gd` `on_records_synced`: every such chunk that is loaded rebuilds, built or still on a worker, a build in flight is superseded, the height map a neighbour's seam guessed for it is dropped, and a superseded build no longer stores its map in the disk cache. The native build config is kept per planet size.

- `native_tests.gd`: heights and strips match the reference for three seeds past 2³¹ at 100 km; a world record without a circumference builds beyond 1,000 km as the reference after a boot on the fabric's planet.
- `terrain_stream_tests.gd`: a record delivered while the chunk is on a worker is what the built chunk stands on, and a pruned one puts a built chunk back on the generator.

- Both paths derive the same 32-bit noise seed (bump `WORLDGEN_VERSION` only if existing worlds change).
- A record arriving during a build marks the chunk dirty for a rebuild; the planet size is read per world.

**Acceptance criteria**
- Suite: native/GDScript height parity for a seed ≥ 2³¹ at 100 km; a record delivered mid-build is reflected after the build; a pre-238 save beyond 1,000 km loads.
