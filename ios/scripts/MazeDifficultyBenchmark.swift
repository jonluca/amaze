import Foundation

/// Reports structural measures separately; feasible route length is not a difficulty score.
package enum MazeDifficultyBenchmark {
    struct Row: Encodable {
        let mode: GameMode
        let number: Int
        let band: String
        let width: Int
        let height: Int
        let cells: Int
        let solutionMoves: Int
        let greedyMoves: Int
        let moveLimit: Int?
        let reachableStops: Int
        let stopsWithThreeOrFourChoices: Int
        let deadEndTiles: Int
        let solutionMovesWithoutNewPaint: Int
        let solutionRevisitedCellSteps: Int
        let unavoidableRevisitedCellStepsLowerBound: Int
        let independentSwipeLowerBound: Int
        let searchSwipeLowerBound: Int
        let exactMinimumSwipes: Int?
        let exactSearchStates: Int
        let exactSearchStatus: EngineAudit.SearchStatus
        let exactSearchMilliseconds: Double
        let perimeterRing: Bool
        let canonicalShape: String
        let generationMilliseconds: Double
    }
    struct Report: Encodable {
        let label: String
        let exactCellLimit: Int
        let exactStateLimit: Int
        let notes: [String]
        let rows: [Row]
    }

    static let exactCellLimit = min(63, max(1, Int(argument("--exact-cells", default: "32")) ?? 32))
    static let exactStateLimit = 80_000

    private static func argument(_ flag: String, default fallback: String) -> String {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return fallback }
        return arguments[index + 1]
    }

    package static func main() throws {
        validateSearch()
        let label = argument("--label", default: "current")
        let output = argument("--output", default: "/tmp/maze-difficulty.json")
        let boardsOutput = argument("--boards-output", default: output.replacingOccurrences(of: ".json", with: "-boards.json"))
        let starts = CommandLine.arguments.contains("--early-only") ? [1] : [1, 21, 101, 1_001, 10_001]
        let modes = [GameMode.endless, .challenge]
        var rows: [Row] = []
        for mode in modes {
            for start in starts {
                let band = "\(start)–\(start + 19)"
                for number in start..<(start + 20) {
                    let started = ProcessInfo.processInfo.systemUptime
                    let level = MazeLevel.generate(number: number, mode: mode)
                    let duration = (ProcessInfo.processInfo.systemUptime - started) * 1_000
                    rows.append(measure(level, band: band, milliseconds: duration))
                }
                print("Measured \(label) \(mode.rawValue) \(band)")
            }
        }
        let report = Report(label: label, exactCellLimit: exactCellLimit, exactStateLimit: exactStateLimit, notes: [
            "Each band contains 20 deterministic levels per mode. Generation timings exclude analysis.",
            "Exact minimum uses breadth-first search over stopping position plus painted-cell mask. A capped search reports only a proven lower bound, never an estimated optimum.",
            "Independent swipe bound selects unpainted witness tiles such that no reachable slide paints two witnesses; each requires a distinct move.",
            "Mandatory revisit bound sums leaf-corridor exits, excluding the largest possible final exit and truncating at the starting tile where appropriate. This counts unavoidable repeated cell steps, not repeated whole moves.",
            "Perimeter-ring geometry identifies the old fallback shape, but does not instrument the generator to distinguish a coincidentally selected ring.",
            "Canonical shape removes translation, rotation and reflection and ignores start location; corridor lengths remain part of geometry.",
            "Greedy route lengths and route-specific revisits are feasible-solution properties, not proofs of human difficulty or optimality."
        ], rows: rows)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: URL(fileURLWithPath: output))
        let examples = modes.flatMap { mode in
            [1, 3, 12, 30].map { MazeLevel.generate(number: $0, mode: mode) }
        }
        try encoder.encode(examples).write(to: URL(fileURLWithPath: boardsOutput))
        print("Saved \(rows.count) boards to \(output)")
        print("Saved \(examples.count) representative boards to \(boardsOutput)")
    }

    static func measure(_ level: MazeLevel, band: String, milliseconds: Double) -> Row {
        let slides = reachableSlides(level)
        let witnessBound = independentSwipeBound(level: level, slides: slides.values.flatMap { $0 })
        let searchStarted = ProcessInfo.processInfo.systemUptime
        let result = minimumSwipes(level, lowerBound: witnessBound)
        let searchDuration = (ProcessInfo.processInfo.systemUptime - searchStarted) * 1_000
        var covered: Set<GridCell> = [level.start]
        var position = level.start
        var emptyMoves = 0
        var revisits = 0
        for direction in level.solution {
            let path = MazeSolver.path(from: position, direction: direction, in: level.openCells)
            guard let destination = path.last else { preconditionFailure("Stored solution includes blocked move") }
            let before = covered.count
            covered.formUnion(path)
            if covered.count == before { emptyMoves += 1 }
            revisits += path.count - (covered.count - before)
            position = destination
        }
        precondition(covered == level.openCells, "Stored solution does not cover board")
        guard let greedy = MazeSolver.coveringRoute(openCells: level.openCells, position: level.start, painted: [level.start])
        else { preconditionFailure("Greedy route did not cover a validated board") }
        let leafTiles = level.openCells.filter { neighbors($0, in: level.openCells).count == 1 }
        return Row(mode: level.mode, number: level.number, band: band,
            width: level.width, height: level.height, cells: level.openCells.count,
            solutionMoves: level.solution.count, greedyMoves: greedy.count,
            moveLimit: level.moveLimit, reachableStops: slides.count,
            stopsWithThreeOrFourChoices: slides.values.filter { $0.count >= 3 }.count,
            deadEndTiles: leafTiles.count, solutionMovesWithoutNewPaint: emptyMoves,
            solutionRevisitedCellSteps: revisits,
            unavoidableRevisitedCellStepsLowerBound: mandatoryReturnBound(level: level, leaves: leafTiles),
            independentSwipeLowerBound: witnessBound, searchSwipeLowerBound: result.lowerBound,
            exactMinimumSwipes: result.minimum, exactSearchStates: result.states, exactSearchStatus: result.status,
            exactSearchMilliseconds: searchDuration,
            perimeterRing: EngineAudit.isPerimeter(level), canonicalShape: canonicalShape(level.openCells),
            generationMilliseconds: milliseconds)
    }

    private static func reachableSlides(_ level: MazeLevel) -> [GridCell: [MazeSlide]] {
        var slides: [GridCell: [MazeSlide]] = [:]
        var pending = [level.start]
        while let cell = pending.popLast() {
            guard slides[cell] == nil else { continue }
            let outgoing = MazeSolver.slides(from: cell, in: level.openCells)
            slides[cell] = outgoing
            pending += outgoing.map(\.destination)
        }
        return slides
    }

    static func independentSwipeBound(level: MazeLevel, slides: [MazeSlide]) -> Int {
        let candidates = level.openCells.subtracting([level.start])
        var conflicts = Dictionary(uniqueKeysWithValues: candidates.map { ($0, Set([$0])) })
        for slide in slides {
            let cells = Set(slide.cells).intersection(candidates)
            for cell in cells { conflicts[cell, default: []].formUnion(cells) }
        }
        // Several deterministic starting orders strengthen this valid packing bound.
        let ordered = candidates.sorted()
        let attempts = min(ordered.count, 8)
        return (0..<attempts).map { offset in
            let first = ordered[offset * ordered.count / attempts]
            var remaining = candidates.subtracting(conflicts[first, default: [first]])
            var count = 1
            while let next = remaining.min(by: { a, b in
                (conflicts[a, default: []].intersection(remaining).count, a)
                    < (conflicts[b, default: []].intersection(remaining).count, b)
            }) {
                remaining.subtract(conflicts[next, default: [next]])
                count += 1
            }
            return count
        }.max() ?? 0
    }

    private static func minimumSwipes(_ level: MazeLevel, lowerBound: Int) -> EngineAudit.SearchResult {
        EngineAudit.shortestSolution(level, search: .difficulty(lowerBound: lowerBound, cellLimit: exactCellLimit,
                                                               stateLimit: exactStateLimit))
    }

    static func neighbors(_ cell: GridCell, in open: Set<GridCell>) -> [GridCell] {
        MoveDirection.allCases.map { cell.neighbor(in: $0) }.filter { open.contains($0) }
    }

    static func mandatoryReturnBound(level: MazeLevel, leaves: Set<GridCell>) -> Int {
        var costs: [Int] = []
        for leaf in leaves where leaf != level.start {
            var previous = leaf
            var cursor = neighbors(leaf, in: level.openCells)[0]
            var distance = 1
            while cursor != level.start {
                let exits = neighbors(cursor, in: level.openCells)
                guard exits.count == 2 else { break }
                (previous, cursor) = (cursor, exits[0] == previous ? exits[1] : exits[0])
                distance += 1
            }
            costs.append(distance)
        }
        return costs.reduce(0, +) - (costs.max() ?? 0)
    }

    static func canonicalShape(_ cells: Set<GridCell>) -> String {
        (0..<8).map { orientation in
            let transformed = cells.map { cell -> GridCell in
                var row = cell.row
                var column = orientation >= 4 ? -cell.column : cell.column
                for _ in 0..<(orientation % 4) { (row, column) = (column, -row) }
                return GridCell(row: row, column: column)
            }
            guard let minimumRow = transformed.map(\.row).min(), let minimumColumn = transformed.map(\.column).min()
            else { preconditionFailure("Cannot normalize an empty maze") }
            return transformed.map { GridCell(row: $0.row - minimumRow, column: $0.column - minimumColumn) }
                .sorted().map { "\($0.row),\($0.column)" }.joined(separator: ";")
        }.sorted()[0]
    }

    static func validateSearch() {
        for size in [2, 4] {
            let open = Set((0..<size).flatMap { row in
                (0..<size).filter { row == 0 || row == size - 1 || $0 == 0 || $0 == size - 1 }
                    .map { GridCell(row: row, column: $0) }
            })
            let level = MazeLevel(number: 1, mode: .endless, width: size, height: size,
                openCells: open, start: GridCell(row: 0, column: 0), solution: [.down, .right, .up, .left], moveLimit: nil)
            let result = minimumSwipes(level, lowerBound: 0)
            precondition(result.minimum == (size == 2 ? 3 : 4))
        }
    }
}
