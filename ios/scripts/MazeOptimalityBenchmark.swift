import Foundation

/// Run with swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark.
/// Times only the exact native minimum calculation, including model construction.
/// References include independent integer flow proofs; levels 8, 72 and 150
/// use retained native proofs and replayed routes.
/// See OPTIMAL_SOLVER.md and Validation/PerfectCounts for provenance.
package enum MazeOptimalityBenchmark {
    private struct Minimum: Encodable {
        let level, minimum, reference: Int
        let milliseconds: Double
    }

    private struct Lookup: Encodable {
        let measurement: String
        let level, minimum: Int
        let milliseconds, generationMilliseconds: Double
    }

    private struct Summary: Encodable {
        let measurement: String
        let levels: Int
        let generationMedianMilliseconds, generationTotalMilliseconds: Double
        let medianMilliseconds, p95Milliseconds, maximumMilliseconds: Double
    }

    private struct CurrentState: Encodable {
        let measurement = "current-state"
        let level, initialMoves, remainingMoves: Int
        let initialColdMilliseconds, currentStateColdMilliseconds: Double
        let suffixCacheLookups: Int
        let suffixCacheMedianMilliseconds, suffixCacheMaximumMilliseconds: Double
    }

    private struct Detour: Encodable {
        let measurement = "detour"
        let level, remainingMoves: Int
        let milliseconds: Double
    }

    private struct Report: Encodable {
        var rows: [any Encodable] = []

        mutating func record(_ row: some Encodable) throws {
            rows.append(row)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            print(String(decoding: try encoder.encode(row), as: UTF8.self))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.unkeyedContainer()
            for row in rows { try container.encode(row) }
        }
    }

    package static func main() async throws {
        let arguments = CommandLine.arguments
        let openingHints = arguments.contains("--opening-hints")
        var report = Report()
        if openingHints || arguments.contains("--catalog-only") {
            try await benchmarkBundledCatalog(openingHints: openingHints, report: &report)
        } else {
            let reprove = arguments.contains("--reprove-catalog")
            if arguments.contains("--current-state-only") { precondition(!reprove) }
            else { try benchmarkMinima(reprove: reprove, report: &report) }
            try await benchmarkCurrentStates(report: &report)
        }
        if let output = arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: URL(fileURLWithPath: output))
        }
    }

    private static func benchmarkMinima(reprove: Bool, report: inout Report) throws {
        // Index zero is level one. These counts are independent of the bundled table.
        let firstHundred = [
            8, 19, 17, 20, 20, 19, 28, 26, 26, 31,
            34, 32, 34, 36, 43, 38, 39, 39, 40, 46,
            40, 51, 44, 47, 42, 42, 42, 50, 46, 58,
            51, 53, 52, 51, 48, 55, 57, 56, 54, 52,
            53, 62, 56, 56, 61, 58, 61, 58, 60, 58,
            57, 61, 59, 58, 54, 62, 63, 64, 65, 62,
            65, 67, 68, 66, 65, 63, 65, 60, 75, 68,
            66, 62, 62, 62, 74, 80, 79, 79, 77, 80,
            76, 77, 77, 81, 75, 82, 80, 78, 81, 76,
            71, 80, 80, 79, 73, 80, 80, 77, 74, 90
        ]
        let sample: [(number: Int, minimum: Int)] = firstHundred.enumerated().map { ($0.offset + 1, $0.element) }
            + [(150, 84), (200, 91), (250, 88), (500, 91), (1_000, 88), (1_001, 85),
               (10_000, 86), (100_000, 89), (1_000_000, 89), (1_000_000_000, 89), (Int.max, 92)]
        // Catalog replay alone cannot detect a legal route that is too long.
        // Reprove the counts with normal gameplay hints, bypassing all caches.
        let entries = MazePerfectMoveCatalog.entries
        precondition(!reprove || entries.count == MazeCatalogGrid.levelCount)
        let reference = reprove ? entries.enumerated().map { (number: $0.offset + 1, minimum: $0.element.minimumMoves) } : sample
        for item in reference {
            let level = MazeLevel.generate(number: item.number, mode: .endless)
            if reprove {
                precondition(MazePerfectMoveCatalog.minimumMoves(for: level) == item.minimum,
                             "Grid mismatch for level \(item.number)")
            }
            let start = ContinuousClock.now
            guard let minimum = MazeOptimality.minimumMoves(for: level) else {
                fatalError("No exact result for level \(item.number)")
            }
            let elapsed = start.duration(to: .now) / .milliseconds(1)
            precondition(minimum == item.minimum, "Incorrect minimum for level \(item.number): \(minimum) != \(item.minimum)")
            try report.record(Minimum(level: item.number, minimum: minimum, reference: item.minimum, milliseconds: elapsed))
        }
        print("Proved \(report.rows.count)/\(reference.count); every reported minimum matches its verified reference count.")
    }

    private static func benchmarkBundledCatalog(openingHints: Bool, report: inout Report) async throws {
        let measurement = openingHints ? "opening-hint" : "bundled-count"
        let cache = MazeMinimumMoveCache(solver: { _, _, _ in
            fatalError("An opening hint unexpectedly started a native proof")
        })
        var lookups: [Lookup] = []
        for number in 1...MazeCatalogGrid.levelCount {
            let generationStart = ContinuousClock.now
            let level = MazeLevel.generate(number: number, mode: .endless)
            let start = ContinuousClock.now
            guard let minimum = MazePerfectMoveCatalog.minimumMoves(for: level) else {
                fatalError("Missing bundled count for canonical Classic level \(number)")
            }
            let elapsed: Double
            if openingHints {
                let hintStart = ContinuousClock.now
                let solution = await cache.solution(for: level, position: level.start, painted: [level.start])
                elapsed = hintStart.duration(to: .now) / .milliseconds(1)
                guard let route = solution, route.count == minimum
                else { fatalError("Missing opening hint for level \(number)") }
                verify(route: route, level: level, position: level.start, painted: [level.start])
            } else {
                elapsed = start.duration(to: .now) / .milliseconds(1)
            }
            lookups.append(Lookup(measurement: measurement, level: number, minimum: minimum, milliseconds: elapsed,
                                  generationMilliseconds: generationStart.duration(to: start) / .milliseconds(1)))
        }
        report.rows += lookups
        let times = lookups.map(\.milliseconds).sorted()
        let generation = lookups.map(\.generationMilliseconds).sorted()
        try report.record(Summary(measurement: "\(measurement)-summary", levels: times.count,
                                  generationMedianMilliseconds: generation[generation.count / 2],
                                  generationTotalMilliseconds: generation.reduce(0, +),
                                  medianMilliseconds: times[times.count / 2],
                                  p95Milliseconds: times[Int(Double(times.count - 1) * 0.95)],
                                  maximumMilliseconds: times[times.count - 1]))
    }

    private static func benchmarkCurrentStates(report: inout Report) async throws {
        for (number, reference) in [(1, 8), (16, 38), (100, 90), (1_000, 88), (Int.max, 92)] {
            let level = MazeLevel.generate(number: number, mode: .endless)
            // The opening-hints benchmark measures offline lookup separately.
            let cache = MazeMinimumMoveCache(useBundledRoutes: false)
            let initialStart = ContinuousClock.now
            guard let route = await cache.solution(
                for: level, position: level.start, painted: [level.start]
            ) else { fatalError("Missing initial proof for level \(number)") }
            let initialMilliseconds = initialStart.duration(to: .now) / .milliseconds(1)
            let moves = route.count
            precondition(moves == reference)
            var position = level.start
            var painted: Set<GridCell> = [position]
            var lookupTimes: [Double] = []
            let halfway = route.count / 2
            var middlePosition = position
            var middlePainted = painted

            // Every position on an exact route has a proved suffix. Measure
            // each hit separately; this loop must never trigger native search.
            for index in 0...route.count {
                let start = ContinuousClock.now
                let cached = await cache.cachedSolution(for: level, position: position, painted: painted)
                lookupTimes.append(start.duration(to: .now) / .milliseconds(1))
                precondition(cached == Array(route.dropFirst(index)))
                if index == halfway {
                    middlePosition = position
                    middlePainted = painted
                }
                guard index < route.count else { break }
                let path = MazeSolver.path(from: position, direction: route[index], in: level.openCells)
                guard let destination = path.last else { preconditionFailure("Blocked cached swipe") }
                position = destination
                painted.formUnion(path)
            }
            precondition(painted == level.openCells)

            let middle = measure(level, from: middlePosition, painted: middlePainted, name: "current-state")
            precondition(middle.moves == moves - halfway)
            lookupTimes.sort()
            try report.record(CurrentState(
                level: number, initialMoves: moves, remainingMoves: middle.moves,
                initialColdMilliseconds: initialMilliseconds, currentStateColdMilliseconds: middle.milliseconds,
                suffixCacheLookups: lookupTimes.count, suffixCacheMedianMilliseconds: lookupTimes[lookupTimes.count / 2],
                suffixCacheMaximumMilliseconds: lookupTimes[lookupTimes.count - 1]
            ))

            if let slide = MazeSolver.slides(from: middlePosition, in: level.openCells)
                .first(where: { $0.direction != route[halfway] }) {
                let detour = measure(level, from: slide.destination, painted: middlePainted.union(slide.cells), name: "detour")
                try report.record(Detour(level: number, remainingMoves: detour.moves, milliseconds: detour.milliseconds))
            }
        }
    }

    private static func measure(_ level: MazeLevel, from position: GridCell, painted: Set<GridCell>, name: String)
        -> (moves: Int, milliseconds: Double) {
        let start = ContinuousClock.now
        let result = MazeNativeOptimizer.solve(level: level, position: position, painted: painted)
        let elapsed = start.duration(to: .now) / .milliseconds(1)
        guard case let .optimal(route) = result else {
            fatalError("Missing \(name) proof for level \(level.number)")
        }
        verify(route: route, level: level, position: position, painted: painted)
        return (route.count, elapsed)
    }

    private static func verify(route: [MoveDirection], level: MazeLevel, position: GridCell, painted: Set<GridCell>) {
        precondition(MazeSolver.covers(route, from: position, painted: painted, in: level.openCells),
                     "The native route must finish exactly on its last move")
    }
}
