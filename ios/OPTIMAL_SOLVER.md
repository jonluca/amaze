# Exact native move optimization

`MazeOptimality` calls `MazeNativeOptimizer` and the source-built
`CPrismOptimizer` package. Small states use breadth-first search. Larger
ones use a specialized dual simplex solver within branch and cut, with
HiGHS as the fallback. All paths minimize swipes.
There is no time, search-node, or difficulty cutoff. Work continues until
the optimum is proved, the caller cancels, or a failure is reported.

## Bundled Classic perfect counts and hints

The first **1,000 Classic levels** bundle their proved starting counts
and optimal routes in `MazePerfectMoveCatalog+Generated.swift`. `MazePerfectMoveCatalog`
checks the mode, level number, dimensions, starting position and exact 256-cell
occupancy mask before returning a count. These in-memory lookups perform no
level generation, file access or native optimization, so a canonical level's
perfect target is available immediately.

These 1,000 Classic boards also have unique wall layouts. An offline seed catalog
selects each board in level order and rejects repeated layouts. It applies the
existing difficulty and playability gates without retaining historical boards.
The native proof generator reuses only exact geometry matches. See [current catalog and proof identity](LEVEL_CATALOG.md).

Across all 1,000 Classic levels in the Release lookup benchmark, the median was
**1.292 µs**, p95 **1.708 µs**, and maximum **0.032667 ms**, excluding generation.
These are measured development-Mac lookup times, not device latency guarantees.

The generator packs four directions per byte, with the first swipe in the low
bits. The current maximum of 100 moves requires 25 bytes per level, or 25,000
bytes for the entire catalog before Base64 encoding. The first route request
decodes the block lazily. A count lookup never decodes it.

The cache uses the bundled route only at the exact start with just that cell
painted. It replays all directions through the game rules before indexing
the route and its optimal suffixes. A player returning to the starting stop
with more paint needs a different proof. On a cache miss, other states,
unrecognized boards and malformed routes go to the native solver.
The independent validator compares every direction to the proof records
in `ios/Validation/PerfectCounts/`.

## Model and correctness

Build a directed graph containing the current position and every reachable
wall-stop position. Each effective swipe is one edge, costs one move, and
paints its traversed cells. Direction matters: reversing a swipe need not
return to the previous stop. Blocked swipes are not edges.

The solver accepts the actual position and complete painted-cell set, so the
same exact model applies after a detour or when resuming a saved run. Coverage
constraints include only cells that still need paint. Previously painted cells
may be unreachable from the current position without making the remaining
problem infeasible. A complete paint set has a zero-move optimum. Invalid
positions and paint outside the board are rejected before native search.

For every edge `e`, the integer variable `x[e] >= 0` counts its traversals.
The model minimizes `sum(x[e])` under three constraints.

1. **Coverage** requires at least one traversal over each unpainted cell.
   If every edge painting A also paints B, A's constraint already ensures B
   and the model can omit B.
2. **Balance** limits departures minus arrivals to zero or one at the start
   and minus one or zero elsewhere. This allows a single endpoint or a
   return to the start.
3. **Connectivity** requires each remaining cell to be reachable using the
   selected edges. For each cell in turn, temporarily redirect the edges
   that paint it to a virtual sink. The prefix of any covering walk through its
   first swipe over that cell reaches the sink. Every cut separating the start
   from this sink must therefore have at least one outgoing traversal.

### Mandatory stops and first arrivals

A stop **dominates** another stop if every path from the start to the
second stop passes through the first. The start dominates itself. For each
other stop, intersect its predecessors' dominator sets and add the stop
itself. Starting with all stops and repeating until the sets stabilize
computes these sets using 256-bit masks.

For each unpainted cell, consider all swipes that could paint it. Each
swipe must visit its source's dominators and its destination. Any stop
common to all those alternatives is mandatory. The first arrival at that
stop cannot come from a source it dominates. Restricting its arrival
constraint to the remaining incoming edges often forces a particular swipe.

Two stops linked in both directions can satisfy separate arrival constraints
by cycling in isolation. If either stop is mandatory and neither is the
start, a route must enter the pair from outside. The solver requires at
least one incoming edge from a source dominated by neither stop.

### Separating additional cuts

The solver uses the continuous relaxation's traversal values as edge capacities.
If less than one unit of flow can reach a sink, the residual graph identifies
cuts with capacity below one. Each new row includes every edge across the cut,
even edges currently assigned zero. The solver adds the rows in a batch and
checks for new cuts throughout the search. The model has one variable per
swipe edge.

For integer counts, each required cell must have a painting edge reachable
from the start. By balance, any disconnected component consists of cycles.
Removing those cycles leaves a covering walk and strictly lowers the objective,
so an optimum has none. Hierholzer's algorithm reconstructs the Euler trail.
Even if a cut were missed, a replayable trail matching the model's proved
lower bound still certifies the true minimum, since every legal walk satisfies
every cut.

`U` bounds the length of a shortest route. A supplied
hint contributes only after replay proves it finishes the current state. Native
greedy routes with four directional tie orders can also tighten the bound after
replay. Otherwise use `N*R`, where N is the number of reachable stops and R the
number of unpainted cells. There are at most R first-paint events. Between
them, repeated-position loops can be removed. This bounds some shortest covering
walk even when the graph is not strongly connected. The game's maximum 16×16
board therefore needs at most 65,280 route slots. Invalid hints never change
the answer or cause an otherwise solvable board to be rejected.

## Exact search and response time

For breadth-first search the solver also removes requirements implied by
reachability. Temporarily block all swipes that satisfy A. If some other
requirement B becomes unreachable from the current stop, every route
satisfying B must satisfy A. The solver can drop A from the search mask.
Removing requirements one at a time keeps a representative when two
requirements imply each other. This works for both paint and first arrivals.

When the number of reachable stops times the number of possible masks fits
in 2²⁰ states, breadth-first search finds the minimum directly. Each edge
costs one swipe. This is particularly useful after much of a board is painted.
Larger problems use the integer model above, retaining the coverage rows
before the reachability reduction to strengthen its continuous relaxation.
Flow checks need only the independent requirements. Every path satisfying
a requirement also reaches its prerequisites, so a flow can be truncated at
the first swipe satisfying each prerequisite. An initial traversal of edges with capacity
at least one also identifies requirements that already have enough flow.

The dual simplex tableau starts with one nonbasic variable per swipe edge
and one basic slack per inequality. Nonnegative edge costs make the initial
dictionary dual feasible. Each cut adds one slack without changing the
reduced costs. The solver pivots to repair negative slacks and reuses
the resulting basis. For balance it only needs lower bounds on net arrivals,
since the sum of net arrivals is zero.

The search splits a fractional edge count into two disjoint integer ranges
at its floor. Both branches are searched unless a certified lower bound
rules out a shorter route. On return, the solver relaxes the branch row
to a globally valid bound and keeps the connectivity cuts.

To check a bound, the solver takes nonnegative row prices `y` from the
tableau and rounds them to fixed point. With `Ax >= b`, `x >= 0` and
`sum(x) <= U`, any such prices give the following bound.

```text
cᵀx = yᵀAx + (c − Aᵀy)ᵀx
    ≥ yᵀb + U · min(0, min_j (c − Aᵀy)_j)
```

The solver evaluates this expression on the original integer inequalities
using 128-bit arithmetic. It rounds up because swipe counts are integral.
A failed pivot can certify infeasibility only if the same check gives a
strictly positive lower bound with the objective set to zero.

The specialized search allows 512 relaxations, 4,096 pivots, 1,024 rows
and 64 recursion levels. If it needs more work or cannot certify the result,
the solver releases the dense tableau and restarts the complete problem in
the uncapped HiGHS integer optimizer. The restart discards branch restrictions.
It may reuse a shorter route after replay to tighten the upper bound.

## Accepting a proof

HiGHS runs serially with unlimited time and node settings, zero relative and
absolute MIP gaps, and feasibility tolerances of `1e-8`. The fallback accepts
a result only when HiGHS reports optimality, the traversal counts are integral,
and the reconstructed integer route length agrees with both its objective and
the conservatively rounded global lower bound. C++ replays the route against
the graph; Swift independently replays every direction through the game's
cell-by-cell slide rules and checks completion at the reported move count.
An incumbent alone cannot supply a perfect target or crown.

The actor cache holds proved routes for 32 recent grids. A state key contains
the stop and a 256-bit paint mask. Each coordinate is checked before setting
its bit. The cache indexes up to 256 suffixes by updating the mask as it
replays the route. Every suffix is optimal because a shorter completion
would shorten the original proved route.

Each grid retains at most 512 indexed states and 65,536 directions of shared
route buffers. Suffixes share a proved route's storage; whole older proofs are
evicted when their retained buffers exceed the budget. At most two native jobs
run concurrently. Identical requests share one solve, cancelling one requester
preserves the other waiters, and a cancelled native job occupies its slot until
it actually exits. Live hint requests go before queued background perfect-target
work, including promotion of an existing queued request for the same state.

The initial level minimum stays separate from its remaining-move minimum, so
progress through the board cannot lower its perfect target or award a false
crown. Cancelled and failed requests are not cached. Native interrupt callbacks
run on the solving thread, preserving the request's cancellation context; C++
exceptions never cross the C interface.

Gameplay and completion progression do not wait for proof. The header shows
**Calculating perfect…**, then **Perfect: N moves**, or a retry action on
failure. Completion can use a proof already available for its immediate crown
presentation. If proof is pending, the level still advances and store-owned
verification records any earned crown later against the captured completed
run, even after the player leaves that level.
Pending completed runs are saved and their proofs resume after relaunch. The
store cancels its native tasks on teardown; obsolete Daily/Duel proofs cancel
when those sessions are left because they do not earn catalog crowns.

## Native source provenance

The package vendors HiGHS 1.15.1 at commit
`04024d701f79feb8e2f18bc3df0dffc04ef05088`, plus narrowly scoped, merged upstream
correctness fixes [3177](https://github.com/ERGO-Code/HiGHS/pull/3177),
[3179](https://github.com/ERGO-Code/HiGHS/pull/3179), and
[3181](https://github.com/ERGO-Code/HiGHS/pull/3181). These address invalid cuts
and a failed solution-repair path that could otherwise yield a false optimum.
The official false-optimum regression models pass with presolve on and off.

[Package documentation](Packages/PrismOptimizer/README.md) records the static
Apple build configuration and licenses;
[patch provenance](Packages/PrismOptimizer/Patches/README.md) records exact
merge commits and checksums. The vendoring script verifies the pinned source
archive, every patch and all 789 source/header files. No optimization code is
downloaded during an app build or at runtime. The MIT core and required
declaration/header notices are included in the app's third-party notices;
optional HiPO providers and GPU support are disabled.

## Validation and reproduction

The standard Release benchmark proves 111 minima across levels 1–100,
150, 200, 250, 500, 1000, 1001, 10000, 100000, 1000000, 1000000000 and
`Int.max`. It also checks all 321 cached suffixes on five sample routes and
replays cold halfway and detour solutions. These measurements include
native proof and replay and exclude level generation. The app can still look
up a bundled starting count without running the search.

Two paired macOS arm64 Release runs on December 18, 2026 compared
the previous certified branch search (`a742e79`) with the specialized
solver. Each column shows both runs. The 1,000-board runs used
`--reprove-catalog`. Both benchmarks bypass the bundled route cache.

| Sample | Solver | Median | p95 | Total |
| --- | --- | ---: | ---: | ---: |
| 111 boards | Previous HiGHS relaxation | 4.60 / 4.59 ms | 15.98 / 16.04 ms | 0.66 / 0.66 s |
| 111 boards | Dominators and dual simplex | 0.60 / 0.60 ms | 3.06 / 2.98 ms | 0.12 / 0.12 s |
| 1,000 Classic levels | Previous HiGHS relaxation | 8.34 / 8.11 ms | 24.65 / 20.33 ms | 11.15 / 9.84 s |
| 1,000 Classic levels | Dominators and dual simplex | 1.29 / 1.29 ms | 5.32 / 5.35 ms | 1.93 / 1.93 s |

All minima matched. These runs were sequential with the test suite idle.
Other activity on the Mac can affect timings. Physical iPhone latency
remains unmeasured. Large integer problems can still take seconds, and
gameplay stays independent of that work.

Across all 1,000 Classic levels, the first hint for each level took
**69 µs** at the median and **83 µs** at p95, including replay and suffix
indexing. No opening started a native solve.

A fresh solve of each Classic board found three stored routes that were
one swipe longer than necessary. The corrected counts are **88** on level
471, **90** on 603, and **86** on 811. An independent OR-Tools CP-SAT model
with traversal balance, coverage and connectivity flow confirmed all three
minima. The regenerated routes bring the catalog total to **85,690 swipes**,
with no changes to geometry or starts.

To compare identical mid-game states even when two shortest routes differ,
replay half of each saved route and give the resulting position and paint
mask to `PrismOptimizerSolveState` without a hint. In one native C++ sweep
of these 1,000 states, total solve time fell from 2.09 s to 0.23 s.
Both versions matched all 1,000 remaining lengths.

The native C API matched a literal-grid breadth-first oracle on all **59,049**
valid 3×3 board, position and paint combinations, with 41,959 feasible and
17,090 infeasible states. The same exhaustive comparison passed with BFS
disabled and again with both BFS and the specialized search disabled to
exercise the HiGHS fallback. Every returned route was replayed. The harness
also checks cancellation, malformed paint, a null paint buffer and insufficient
output capacity. The engine suite checks all four rotations of levels 405 and
905 without supplied hints, since the new edge ordering changes the pivot
and branch choices while preserving the minimum.

Run these checks from the repository root.

```sh
swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark /tmp/minima.json
swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark --current-state-only /tmp/current-states.json
swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark --catalog-only /tmp/bundled-counts.json
swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark --opening-hints /tmp/opening-hints.json
swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark --reprove-catalog /tmp/proved-counts.json
python3 ios/Packages/PrismOptimizer/scripts/vendor_highs.py --check
ios/Packages/PrismOptimizer/scripts/check_upstream_regressions.sh
ios/Packages/PrismOptimizer/scripts/check_current_state_oracle.sh
ios/Packages/PrismOptimizer/scripts/check_current_state_oracle.sh --force-branch
ios/Packages/PrismOptimizer/scripts/check_current_state_oracle.sh --force-mip-all
ios/Packages/PrismOptimizer/scripts/check_apple_builds.sh
```

The benchmark fails on any missing proof or incorrect reference count and
excludes generation from solve timing. Its current-state section samples levels
1, 16, 100, 1000 and `Int.max`, checking cold halfway solves against independently
proved route suffix lengths and replaying detour routes. It reports initial and
current-state cold solve times separately from median and maximum warm suffix
cache lookup times. `--current-state-only` runs this bounded sample without the
full initial-level sweep. The exhaustive current-state test additionally
compares all 1,458 valid geometry/position/paint-set combinations of 2x3 boards
against a separate literal-grid breadth-first search.

`--catalog-only` checks all 1,000 current Classic grids and measures only the
bundled count lookup, excluding generation and any native route optimization.

`--opening-hints` measures the first hint request on each Classic level,
including route decoding, replay and suffix indexing. It fails if a request
starts native work. The regular cold benchmarks bypass bundled routes.

`--reprove-catalog` checks each grid and compares all 1,000 bundled counts
against fresh native solves using the generated hints. This catches
suboptimal saved routes that a simple replay would accept.
The oracle's `--force-branch` mode bypasses BFS. Both `--force-mip` and
`--force-mip-all` also bypass the branch search to test the fallback directly.
The former samples every seventeenth state, and the latter runs all states.
