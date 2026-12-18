/// A small snapshot of the current attempt. Generated and restored directions
/// are never evidence that the player has missed the perfect target.
struct PerfectMoveFeedback: Equatable, Sendable {
    let moves: Int
    let isExact: Bool
    private let minimumTotal: Int

    init(run: MazeRun) {
        moves = run.moves
        let complete = run.isComplete
        isExact = complete || run.hintIsOptimal
        // An unfinished board needs at least one more swipe, even if the
        // solver hasn't caught up yet. Previous proofs remain lower bounds.
        let nextMove = moves == Int.max ? moves : moves + 1
        minimumTotal = complete ? moves : max(nextMove, run.lastProvenTotalMoves ?? 0)
    }

    func extraMoves(over target: Int) -> Int {
        guard moves > 0, target > 0 else { return 0 }
        return max(0, minimumTotal - target)
    }
}
