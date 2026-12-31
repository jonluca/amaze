import XCTest
@testable import PrismRoll

/// Independent raw-grid search and replay for both native solver entry points.
class MazeOptimizerTestCase: XCTestCase {
    func assertProof(
        _ result: MazeNativeOptimizer.Result,
        level: MazeLevel, position: GridCell, painted: Set<GridCell>, expected: Int?, context: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let expected else {
            XCTAssertEqual(result, .infeasible, context, file: file, line: line)
            return
        }
        guard case let .optimal(route) = result else {
            return XCTFail("Expected \(expected) moves for \(context), got \(result)", file: file, line: line)
        }
        XCTAssertEqual(result.minimum, expected, context, file: file, line: line)
        XCTAssertEqual(route.count, expected, context, file: file, line: line)
        var cursor = position
        var covered = painted
        for direction in route {
            XCTAssertNotEqual(covered, level.openCells, "Continued after completion: \(context)", file: file, line: line)
            let path = literalSlide(cells: level.openCells, position: cursor, direction: direction)
            guard let destination = path.last else {
                return XCTFail("Blocked direction: \(context)", file: file, line: line)
            }
            cursor = destination
            covered.formUnion(path)
        }
        XCTAssertEqual(covered, level.openCells, context, file: file, line: line)
    }

    func oracleMinimum(level: MazeLevel, position: GridCell, painted: Set<GridCell>) -> Int? {
        let initial = OracleState(position: position, painted: painted)
        var queue = [(initial, 0)]
        var visited: Set<OracleState> = [initial]
        var cursor = 0
        while cursor < queue.count {
            let (state, moves) = queue[cursor]
            cursor += 1
            if state.painted == level.openCells { return moves }
            for direction in MoveDirection.allCases {
                let path = literalSlide(cells: level.openCells, position: state.position, direction: direction)
                guard let destination = path.last else { continue }
                let next = OracleState(position: destination, painted: state.painted.union(path))
                if visited.insert(next).inserted { queue.append((next, moves + 1)) }
            }
        }
        return nil
    }

    func literalSlide(cells: Set<GridCell>, position: GridCell, direction: MoveDirection) -> [GridCell] {
        let delta: (Int, Int) = switch direction {
        case .up: (-1, 0)
        case .down: (1, 0)
        case .left: (0, -1)
        case .right: (0, 1)
        }
        var path: [GridCell] = []
        var cursor = position
        while true {
            let next = GridCell(row: cursor.row + delta.0, column: cursor.column + delta.1)
            guard cells.contains(next) else { return path }
            path.append(next)
            cursor = next
        }
    }

    func board(
        width: Int, height: Int, cells: Set<GridCell>, start: GridCell, hint: [MoveDirection] = []
    ) -> MazeLevel {
        MazeLevel(number: 1, mode: .endless, width: width, height: height,
                  openCells: cells, start: start, solution: hint, moveLimit: nil)
    }

    private struct OracleState: Hashable {
        let position: GridCell
        let painted: Set<GridCell>
    }
}
