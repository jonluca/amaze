# Classic perfect move count

Classic levels show a gold crown and **Perfect: N moves** beside the move
count, including on coin boards. N is the fewest swipes from the starting
position and stays fixed throughout play. Other modes keep their own summaries.

**Settings → Classic → Show extra moves** is on by default. When the player
can no longer reach the target, the crown splits once and fades to an outline.
**Perfect: 8 (+2)** means the shortest finish now takes 10 moves in total.
Later detours update the count silently. Restarting restores the crown. The
effect respects Reduce Motion and the Haptics setting. VoiceOver announces the
first miss and reads the extra moves separately from the fixed target.

**Undo** beside Restart backs up one successful swipe at a time until the
Classic level is complete. It restores the ball, paint and move count. Returning
to an optimal path restores the gold crown, which can break again on a new
detour. The current level saves its undo history across launches. For older
saves, history starts with the first new swipe. Coins already earned stay in
the wallet and collecting the same coin again pays nothing.

The counter reuses the live hint solver. A verified route gives the fewest
total moves as moves taken plus the length of the remaining route. Taking a
different direction can still tie the best route, so a deviation alone never
breaks the crown. While a new proof is pending, the last confirmed total
remains a lower bound. An unfinished board also needs at least one more swipe.
Blocked swipes cost nothing. Turning feedback off leaves the fixed target,
hints and saved awards unchanged.

The row shows **Calculating perfect…** while native integer optimization proves
the answer. There is no time, search-node, or difficulty cutoff and no
best-known approximation. If work fails, **Retry perfect count** starts a new
attempt. The row stays present throughout, and gameplay remains available.

The solver searches the immutable grid used by gameplay, reconstructs an
optimal route, and independently replays it through `MazeRun`. A generated
hint is only a verified upper bound, never a perfect count: Level 16's stored
hint takes 46 moves, while its exact minimum is 38. Existing saved optimal
completions can supply their already-proved minimum immediately.

An actor performs optimization away from the main actor and caches only proved
minima for 32 recent grids. Identity includes dimensions, open cells and start.
Leaving a level cancels its view's request; cancelled or failed work is not
cached, so revisiting or retrying can calculate it again.

Completion progression never waits for an unfinished proof. A ready result can
show the immediate perfect-solve celebration; otherwise the player advances
while store-owned verification continues. The captured completed run receives
its earned crown when verification finishes, even if another level is open.
Pending completed runs survive app restart and resume verification on launch.
Meeting the displayed minimum and earning the saved crown use the same proof.

[The algorithm and native package notes](OPTIMAL_SOLVER.md) explain the integer
flow model, source pin, three merged upstream correctness backports and
reproduction commands. Final mathematical validation matches all 111 sampled
canonical levels and all 2,304 independent 3×3 board/start oracle cases. Local
native, UI and benchmark evidence is retained under `artifacts/NativeOptimizer/`.
