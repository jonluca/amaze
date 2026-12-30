import Foundation
import XCTest
@testable import PrismRoll

final class MazeRunOptimalHintTests: XCTestCase {
    func testUndoRestoresTheProvedRouteAndCrownButNeverTrustsSavedProofs() throws {
        var run = MazeRun(level: square())
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        run.move(.right, recordUndo: true)
        let first = run
        run.move(.left, recordUndo: true)
        XCTAssertTrue(run.installOptimalRoute([.down, .right]))
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 1)
        var resumed = try JSONDecoder().decode(MazeRun.self, from: JSONEncoder().encode(run))

        XCTAssertTrue(run.undo())
        XCTAssertEqual(run, first)
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .down)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 0)
        run.move(.down, recordUndo: true)
        run.move(.left, recordUndo: true)
        XCTAssertTrue(run.isComplete)
        XCTAssertEqual(run.moves, 3)
        XCTAssertFalse(run.undo())

        XCTAssertTrue(resumed.undo())
        XCTAssertEqual(resumed.painted, first.painted)
        XCTAssertFalse(resumed.hintIsOptimal)
        XCTAssertFalse(resumed.hintIsGuaranteed)
        XCTAssertNil(resumed.lastProvenTotalMoves)
    }

    func testUndoingACoinPickupCannotPayTwice() throws {
        var run = MazeRun(level: .generate(number: 5, mode: .endless))
        var progress = ProgressData()
        for direction in run.level.solution {
            let previous = run
            run.move(direction, recordUndo: true)
            guard progress.awardCollectedCoins(for: run) > 0 else { continue }
            let balance = progress.points
            XCTAssertTrue(run.undo())
            XCTAssertEqual(run, previous)
            run.move(direction, recordUndo: true)
            XCTAssertEqual(progress.awardCollectedCoins(for: run), 0)
            XCTAssertEqual(progress.points, balance)
            return
        }
        XCTFail("Expected a coin pickup on Level 5")
    }

    func testDifferentOptimalOpeningsKeepTheCrown() async throws {
        let level = MazeLevel.generate(number: 5, mode: .endless)
        let target = try XCTUnwrap(MazePerfectMoveCatalog.minimumMoves(for: level))
        XCTAssertEqual(target, 20)
        let cache = MazeMinimumMoveCache()
        for direction in [MoveDirection.up, .right] {
            var run = MazeRun(level: level)
            XCTAssertFalse(run.move(direction).isEmpty)
            guard case let .optimal(_, route) = await cache.solution(
                for: level, position: run.position, painted: run.painted
            ) else { return XCTFail("Missing proof for \(direction)") }
            XCTAssertTrue(run.installOptimalRoute(route))
            let feedback = PerfectMoveFeedback(run: run)
            XCTAssertTrue(feedback.isExact)
            XCTAssertEqual(feedback.extraMoves(over: target), 0)
        }
    }

    func testOnlyProvedDetoursRaiseTheCountAndPendingWorkKeepsTheLastPenalty() throws {
        var run = MazeRun(level: square())
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        XCTAssertTrue(run.move(.up).isEmpty)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 0)
        run.move(.right)
        run.move(.left)
        XCTAssertFalse(PerfectMoveFeedback(run: run).isExact)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 0, "A fallback hint isn't proof")
        XCTAssertTrue(run.installOptimalRoute([.down, .right]))
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 1)

        let restored = try JSONDecoder().decode(MazeRun.self, from: JSONEncoder().encode(run))
        XCTAssertFalse(PerfectMoveFeedback(run: restored).isExact)
        XCTAssertEqual(PerfectMoveFeedback(run: restored).extraMoves(over: 3), 0)
        run.move(.right)
        XCTAssertFalse(PerfectMoveFeedback(run: run).isExact)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 1)
        XCTAssertTrue(run.installOptimalRoute([.down, .left]))
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 2)
        run.move(.down)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 2)
        run.move(.left)
        XCTAssertTrue(run.isComplete)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 2)
        run.reset()
        XCTAssertNil(run.lastProvenTotalMoves)
        XCTAssertEqual(PerfectMoveFeedback(run: run).extraMoves(over: 3), 0)
    }

    func testUnfinishedBoardAtTargetCannotBePerfectEvenWithoutAProof() {
        var run = MazeRun(level: square())
        for direction in [MoveDirection.down, .up, .down] { run.move(direction) }
        let pending = PerfectMoveFeedback(run: run)
        XCTAssertFalse(pending.isExact)
        XCTAssertEqual(pending.extraMoves(over: 3), 1)
        run.move(.right)
        run.move(.up)
        let finished = PerfectMoveFeedback(run: run)
        XCTAssertTrue(finished.isExact)
        XCTAssertEqual(finished.extraMoves(over: 3), 2)
    }

    func testProvedRouteRetainsOptimalityWhileFollowingItsSuffix() {
        var run = MazeRun(level: square())
        XCTAssertFalse(run.hintIsOptimal)
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .right)

        run.move(.right)
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .down)
        run.move(.down)
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .left)
        run.move(.left)
        XCTAssertTrue(run.isComplete)
        XCTAssertNil(run.hintDirection)
    }

    func testBlockedSwipePreservesProofButADeviationInvalidatesIt() {
        var run = MazeRun(level: square())
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        XCTAssertTrue(run.move(.up).isEmpty)
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .right)

        run.move(.right)
        run.move(.left)
        XCTAssertFalse(run.hintIsOptimal)
        XCTAssertEqual(run.position, run.level.start)
        // The top row is already painted after the detour, so this completion
        // is optimal for the current state even though the start is unchanged.
        XCTAssertTrue(run.installOptimalRoute([.down, .right]))
        XCTAssertTrue(run.hintIsOptimal)
        XCTAssertEqual(run.hintDirection, .down)
    }

    func testRejectsIncompleteBlockedOrOverlongRoutesWithoutChangingExistingProof() {
        var run = MazeRun(level: square())
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        let original = run
        for invalid in [[], [.right], [.up, .right, .down, .left], [.right, .down, .left, .up]] as [[MoveDirection]] {
            XCTAssertFalse(run.installOptimalRoute(invalid))
            XCTAssertEqual(run, original)
        }
    }

    func testResetAndRestorationRequireFreshOptimalityProof() throws {
        var run = MazeRun(level: square())
        XCTAssertTrue(run.installOptimalRoute([.right, .down, .left]))
        run.move(.right)
        let data = try JSONEncoder().encode(run)
        let restored = try JSONDecoder().decode(MazeRun.self, from: data)
        XCTAssertEqual(restored.hintDirection, .down)
        XCTAssertEqual(restored.position, run.position)
        XCTAssertEqual(restored.painted, run.painted)
        XCTAssertEqual(restored.moves, run.moves)
        XCTAssertFalse(restored.hintIsOptimal, "Stored directions are not a persisted native proof")

        run.reset()
        XCTAssertEqual(run.position, run.level.start)
        XCTAssertEqual(run.painted, [run.level.start])
        XCTAssertFalse(run.hintIsOptimal)
    }

    func testInvalidSavedHintIsReplannedWithoutDiscardingTheRun() throws {
        var run = MazeRun(level: square())
        run.move(.right)
        let data = try JSONEncoder().encode(run)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for route in [["right"], ["down"], ["unknown"]] {
            saved["hintRoute"] = route
            let restored = try JSONDecoder().decode(MazeRun.self, from: JSONSerialization.data(withJSONObject: saved))
            XCTAssertEqual(restored, run)
            XCTAssertFalse(restored.hintIsOptimal)
        }
    }

    private func square() -> MazeLevel {
        let cells = Set((0..<2).flatMap { row in
            (0..<2).map { GridCell(row: row, column: $0) }
        })
        return MazeLevel(number: 1, mode: .endless, width: 2, height: 2,
                         openCells: cells, start: GridCell(row: 0, column: 0),
                         solution: [.right, .down, .left], moveLimit: nil)
    }
}
