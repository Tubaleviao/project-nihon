# Roadmap history — Phase 387

## Phase 387 — The planet bake loads once per world

Every re-scope snapshot carries `seed`, and `set_world_seed` clears and reinstalls the bake synchronously: a sha256 and a 500k-cell loop on the main thread while chunk workers read the same dictionary without a lock. Review of 2026-12-22, issues #951.

**Done (2026-12-22).** `TerrainSlice.set_world_seed` and `set_world_circumference` return at once for the world already adopted, so a re-scope snapshot clears no cache and reloads no bake. A joining client's bake file is read, hashed and parsed on the `BakeJob` worker, and `Hydrology` swaps in a whole new bake table rather than changing the one chunk workers read. Tests: `planet_bake_tests.gd`, and a second harness scenario (`NET_HARNESS_WORLD=baked tools/net_harness.sh`, in CI) on an 800 km baked planet: a client walks over an area-of-interest boundary and back, keeps the same bake table, and draws no frame over 250 ms.

- `set_world_seed` is a no-op for an unchanged seed; a new bake is built off-thread and published atomically.
- The harness world gets a bake so the path is tested.

**Acceptance criteria**
- Suite: crossing an area-of-interest boundary does not reload the bake; harness: a baked world walks across a re-scope with no frame over budget.
