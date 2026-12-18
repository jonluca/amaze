# Shared numbered levels

A regular level is identified by its mode and positive level number. Every player
gets the same board for that pair. Nonpositive numbers normalize to level 1.
Generation uses SplitMix64 with fixed mode salts, stable cell/direction ordering,
and explicit seed variations. It does not depend on installation, player, date,
clock, device speed, or Swift hash order. Coins use a separate fixed seed.
Time Rush stages use an explicit difficulty number alongside their seeded identity.

## Unique Classic levels 1–1000

`MazeClassicSeedCatalogGenerator` builds the catalog offline in level order. For
each level it selects the first deterministic seed variation that passes the
existing difficulty/playability requirements and has a wall layout distinct from
all earlier selected levels. The current catalog contains 1,000 distinct layouts
even when starting positions are ignored.

`MazeClassicBoardSeeds` bundles the selected variations. The offline proof
generator always rebuilds each level from these seeds so it can detect stale
catalog entries. It stores the original gameplay solution alongside the existing
grid and shortest hint route. Each gameplay solution occupies 36 bytes including
its length, with four swipes per byte.

Opening a numbered Classic level unpacks its grid, replays its gameplay solution,
and places coins using the usual separate seed. A missing or invalid solution
falls back to the seeded generator. Other modes, Classic levels above 1000, and
requests with a separate difficulty number use procedural generation.
`Validation/PerfectCounts/classic-seeds-1-1000.json` records the seeds and grids.

Procedural candidates use four 64-bit words for a grid of up to 16×16 cells.
Directional sweeps build each slide from the next cell's endpoint and paint
mask. Tarjan's algorithm groups mutually reachable stops and counts the cells
their slides cover. It visits stops in row-major order and keeps the last group
to finish on ties. The generator reuses the graph for difficulty checks and
route planning unless removing cells changes the walls. The minimum segment
cover uses the graph's corridor endpoints directly for bipartite matching.

```sh
swift run --package-path ios/EnginePackage -c release MazeClassicSeedCatalogGenerator --check
swift run --package-path ios/EnginePackage -c release MazePerfectCountCatalogGenerator --check
python3 ios/scripts/verify_perfect_counts.py
```

## Perfect counts and progress

The first 1,000 Classic levels bundle exact minimum counts and shortest routes,
matched against the complete grid and starting cell before use. At an untouched
start, the app replays the route before caching it and its optimal suffixes.
Uncached positions and paint patterns trigger a background proof. Gameplay
never waits for a proof.

The Levels tab shows completion checkmarks, best moves, and crowns for verified
optimal runs. Progress records use mode and level number, with a stage index for
Time Rush. Each record includes a compact exact grid identity. A different grid
starts a new record; an unverified move count cannot overwrite a proven minimum.
Saved pending Classic completions that do not match the current catalog are
discarded. There are no separate historical-board records or legacy proof rules.
Daily challenges and Duels do not write numbered-level records.

Completion and coin rewards remain claim-once operations. Matching saved runs
retain position and painted cells; grid identity is checked before reusing run
state or cached proof data. `hasSameGrid(as:)` ignores route and reward metadata.

## Regression checks

`MazeClassicUniquenessTests` compares all 1,000 bundled boards against seeded
generation, including routes and coins. It also checks uniqueness, difficulty,
recoverability, completing routes, exact count availability, and deterministic
out-of-order/concurrent requests. `LevelCatalogTests` records current catalog
fingerprints with FNV-1a over sorted cell arrays. Native tests compare independent
reference cases and replay optimal routes. Progress tests verify exact-grid proof
reuse and rejection of unverified counts. See [validation evidence](VALIDATION.md).
