import XCTest
@testable import PrismRoll

final class MazeCurrentStateCacheTests: XCTestCase {
    func testTwoRealNativeProofsCanRunConcurrently() async {
        let cache = MazeMinimumMoveCache(useBundledRoutes: false)
        let medium = MazeLevel.generate(number: 16, mode: .endless)
        let large = MazeLevel.generate(number: 100, mode: .endless)
        async let mediumSolution = cache.solution(for: medium, position: medium.start, painted: [medium.start])
        async let largeSolution = cache.solution(for: large, position: large.start, painted: [large.start])
        let results = await (mediumSolution, largeSolution)
        XCTAssertEqual(results.0?.count, 38)
        XCTAssertEqual(results.1?.count, 90)
    }

    func testEveryProvenSuffixIsImmediatelyAvailableWithoutAnotherSolve() async throws {
        let cache = MazeMinimumMoveCache()
        let level = MazeLevel.generate(number: 100, mode: .endless)
        guard let route = await cache.solution(
            for: level, position: level.start, painted: [level.start]
        ) else { return XCTFail("Missing initial proof") }

        var position = level.start
        var painted: Set<GridCell> = [position]
        for index in 0...route.count {
            let cached = await cache.cachedSolution(for: level, position: position, painted: painted)
            XCTAssertEqual(cached, Array(route.dropFirst(index)))
            guard index < route.count else { break }
            let path = MazeSolver.path(from: position, direction: route[index], in: level.openCells)
            position = try XCTUnwrap(path.last)
            painted.formUnion(path)
        }
        let initialMinimum = await cache.cachedMinimumMoves(for: level)
        XCTAssertEqual(initialMinimum, route.count, "Suffix insertion must not evict the same grid's starting proof")
    }

    func testCurrentStateCacheSeparatesPaintHistoryAndPosition() async {
        let cache = MazeMinimumMoveCache()
        let level = square()
        let origin = level.start
        let topRight = GridCell(row: 0, column: 1)
        let painted: Set<GridCell> = [origin, topRight, GridCell(row: 1, column: 0)]

        let original = await cache.solution(for: level, position: origin, painted: [origin])
        XCTAssertEqual(original?.count, 3)
        let missingHistory = await cache.cachedSolution(for: level, position: origin, painted: painted)
        XCTAssertNil(missingHistory)

        let remaining = await cache.solution(for: level, position: origin, painted: painted)
        XCTAssertEqual(remaining?.count, 2)
        let differentPosition = await cache.solution(for: level, position: topRight, painted: painted)
        XCTAssertEqual(differentPosition?.count, 1)
        let originalAgain = await cache.cachedSolution(for: level, position: origin, painted: [origin])
        XCTAssertEqual(originalAgain?.count, 3)
    }

    func testCachedPaintMaskDistinguishesAllWordsAndRejectsOutOfRangeCoordinates() async {
        let cache = MazeMinimumMoveCache()
        let level = MazeLevel.generate(number: 100, mode: .endless)
        let complete = await cache.solution(for: level, position: level.start, painted: level.openCells)
        XCTAssertEqual(complete, [])
        for word in 0..<4 {
            guard let cell = level.openCells.first(where: { $0.row / 4 == word && $0 != level.start }) else {
                return XCTFail("Expected a painted cell in word \(word)")
            }
            let missing = level.openCells.subtracting([cell])
            let partial = await cache.cachedSolution(for: level, position: level.start, painted: missing)
            XCTAssertNil(partial)
            // Flattening without a bounds check would give this cell the same bit.
            let alias = GridCell(row: cell.row + 1, column: cell.column - 16)
            let invalid = await cache.solution(for: level, position: level.start, painted: missing.union([alias]))
            XCTAssertNil(invalid)
        }
        let outside = GridCell(row: Int.max, column: Int.min)
        let invalid = await cache.cachedSolution(for: level, position: level.start,
                                                 painted: level.openCells.union([outside]))
        XCTAssertNil(invalid)
    }

    func testCompletedCurrentStateDoesNotOverwriteTheInitialPerfectTarget() async {
        let cache = MazeMinimumMoveCache()
        let level = square()
        let completed = await cache.solution(for: level, position: level.start, painted: level.openCells)
        XCTAssertEqual(completed, [])
        let uncachedInitial = await cache.cachedMinimumMoves(for: level)
        XCTAssertNil(uncachedInitial)
        let initial = await cache.minimumMoves(for: level)
        XCTAssertEqual(initial, 3)
    }

    func testCancelledCurrentStateRequestCanBeRetried() async {
        let cache = MazeMinimumMoveCache()
        let level = square()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await cache.solution(for: level, position: level.start, painted: [level.start])
        }
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        let missing = await cache.cachedSolution(for: level, position: level.start, painted: [level.start])
        XCTAssertNil(missing)
        let retried = await cache.solution(for: level, position: level.start, painted: [level.start])
        XCTAssertEqual(retried?.count, 3)
    }

    private func square() -> MazeLevel {
        let cells = Set((0..<2).flatMap { row in
            (0..<2).map { GridCell(row: row, column: $0) }
        })
        return MazeLevel(number: 1, mode: .endless, width: 2, height: 2,
                         openCells: cells, start: GridCell(row: 0, column: 0),
                         solution: [], moveLimit: nil)
    }
}
