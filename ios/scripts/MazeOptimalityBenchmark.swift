import Foundation

/// Run with swift run --package-path ios/EnginePackage -c release MazeOptimalityBenchmark.
/// Times only the exact native minimum calculation, including model construction.
/// References include independent integer flow proofs; levels 8, 72 and 150
/// use retained native proofs and replayed routes.
/// See OPTIMAL_SOLVER.md and Validation/PerfectCounts for provenance.
package enum MazeOptimalityBenchmark {
    package static func main() async throws {
        let openingHints = CommandLine.arguments.contains("--opening-hints")
        if openingHints || CommandLine.arguments.contains("--catalog-only") {
            try await benchmarkBundledCatalog(openingHints: openingHints)
            return
        }
        let currentStateOnly = CommandLine.arguments.contains("--current-state-only")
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
        let reproveCatalog = CommandLine.arguments.contains("--reprove-catalog")
        var reference = sample
        if reproveCatalog {
            precondition(!currentStateOnly && MazePerfectMoveCatalog.entries.count == 1_000)
            reference = MazePerfectMoveCatalog.entries.enumerated().map { index, entry in
                (index + 1, entry.minimumMoves)
            }
        }
        let clock = ContinuousClock()
        var results: [[String: Any]] = []
        for item in currentStateOnly ? [] : reference {
            let level = MazeLevel.generate(number: item.number, mode: .endless)
            if reproveCatalog {
                precondition(MazePerfectMoveCatalog.minimumMoves(for: level) == item.minimum,
                             "Grid mismatch for level \(item.number)")
            }
            let start = clock.now
            guard let minimum = MazeOptimality.minimumMoves(for: level) else {
                fatalError("No exact result for level \(item.number)")
            }
            let elapsed = milliseconds(start.duration(to: clock.now))
            precondition(minimum == item.minimum, "Incorrect minimum for level \(item.number): \(minimum) != \(item.minimum)")
            let result: [String: Any] = [
                "level": item.number, "minimum": minimum,
                "reference": item.minimum, "milliseconds": elapsed
            ]
            results.append(result)
            try report(result)
        }
        if !currentStateOnly {
            print("Proved \(results.count)/\(reference.count); every reported minimum matches its verified reference count.")
        }
        results.append(contentsOf: try await benchmarkCurrentStates())
        try write(results)
    }

    private static func benchmarkBundledCatalog(openingHints: Bool) async throws {
        let clock = ContinuousClock()
        let measurement = openingHints ? "opening-hint" : "bundled-count"
        let cache = MazeMinimumMoveCache(solver: { _, _, _ in
            fatalError("An opening hint unexpectedly started a native proof")
        })
        var results: [[String: Any]] = []
        var lookupTimes: [Double] = []
        var generationTimes: [Double] = []
        for number in 1...1_000 {
            let generationStart = clock.now
            let level = MazeLevel.generate(number: number, mode: .endless)
            let start = clock.now
            guard let minimum = MazePerfectMoveCatalog.minimumMoves(for: level) else {
                fatalError("Missing bundled count for canonical Classic level \(number)")
            }
            let elapsed: Double
            if openingHints {
                let hintStart = clock.now
                let solution = await cache.solution(for: level, position: level.start, painted: [level.start])
                elapsed = milliseconds(hintStart.duration(to: clock.now))
                guard case let .optimal(moves, route) = solution, moves == minimum, route.count == minimum
                else { fatalError("Missing opening hint for level \(number)") }
                verify(route: route, level: level, position: level.start, painted: [level.start])
            } else {
                elapsed = milliseconds(start.duration(to: clock.now))
            }
            lookupTimes.append(elapsed)
            let generation = milliseconds(generationStart.duration(to: start))
            generationTimes.append(generation)
            results.append([
                "measurement": measurement, "level": number,
                "minimum": minimum, "milliseconds": elapsed,
                "generationMilliseconds": generation
            ])
        }
        lookupTimes.sort()
        generationTimes.sort()
        let summary: [String: Any] = [
            "measurement": "\(measurement)-summary", "levels": lookupTimes.count,
            "generationMedianMilliseconds": generationTimes[generationTimes.count / 2],
            "generationTotalMilliseconds": generationTimes.reduce(0, +),
            "medianMilliseconds": lookupTimes[lookupTimes.count / 2],
            "p95Milliseconds": lookupTimes[Int(Double(lookupTimes.count - 1) * 0.95)],
            "maximumMilliseconds": lookupTimes.last!
        ]
        results.append(summary)
        try report(summary)
        try write(results)
    }

    private static func benchmarkCurrentStates() async throws -> [[String: Any]] {
        let clock = ContinuousClock()
        var results: [[String: Any]] = []
        for (number, reference) in [(1, 8), (16, 38), (100, 90), (1_000, 88), (Int.max, 92)] {
            let level = MazeLevel.generate(number: number, mode: .endless)
            // The opening-hints benchmark measures offline lookup separately.
            let cache = MazeMinimumMoveCache(useBundledRoutes: false)
            let initialStart = clock.now
            guard case let .optimal(moves, route) = await cache.solution(
                for: level, position: level.start, painted: [level.start]
            ) else { fatalError("Missing initial proof for level \(number)") }
            let initialMilliseconds = milliseconds(initialStart.duration(to: clock.now))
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
                let start = clock.now
                let cached = await cache.cachedSolution(for: level, position: position, painted: painted)
                lookupTimes.append(milliseconds(start.duration(to: clock.now)))
                precondition(cached == .optimal(moves: moves - index, route: Array(route.dropFirst(index))))
                if index == halfway {
                    middlePosition = position
                    middlePainted = painted
                }
                guard index < route.count else { break }
                let path = MazeSolver.path(from: position, direction: route[index], in: level.openCells)
                precondition(!path.isEmpty)
                position = path.last!
                painted.formUnion(path)
            }
            precondition(painted == level.openCells)

            let stateStart = clock.now
            let current = MazeNativeOptimizer.solve(level: level, position: middlePosition, painted: middlePainted)
            let stateMilliseconds = milliseconds(stateStart.duration(to: clock.now))
            guard case let .optimal(remaining, currentRoute) = current else {
                fatalError("Missing current-state proof for level \(number)")
            }
            precondition(remaining == moves - halfway)
            verify(route: currentRoute, level: level, position: middlePosition, painted: middlePainted)

            lookupTimes.sort()
            let result: [String: Any] = [
                "measurement": "current-state", "level": number,
                "initialMoves": moves, "remainingMoves": remaining,
                "initialColdMilliseconds": initialMilliseconds,
                "currentStateColdMilliseconds": stateMilliseconds,
                "suffixCacheLookups": lookupTimes.count,
                "suffixCacheMedianMilliseconds": lookupTimes[lookupTimes.count / 2],
                "suffixCacheMaximumMilliseconds": lookupTimes.last!
            ]
            results.append(result)
            try report(result)

            // Also measure a real deviation from the optimum, where both the
            // position and paint set differ and a suffix is no longer enough.
            if let detour = MazeSolver.slides(from: middlePosition, in: level.openCells)
                .first(where: { $0.direction != route[halfway] }) {
                let detourPosition = detour.destination
                let detourPainted = middlePainted.union(detour.cells)
                let detourStart = clock.now
                let detourResult = MazeNativeOptimizer.solve(
                    level: level, position: detourPosition, painted: detourPainted
                )
                let detourMilliseconds = milliseconds(detourStart.duration(to: clock.now))
                guard case let .optimal(detourMoves, detourRoute) = detourResult else {
                    fatalError("Missing detour proof for level \(number)")
                }
                verify(route: detourRoute, level: level, position: detourPosition, painted: detourPainted)
                let detourMeasurement: [String: Any] = [
                    "measurement": "detour", "level": number,
                    "remainingMoves": detourMoves, "milliseconds": detourMilliseconds
                ]
                results.append(detourMeasurement)
                try report(detourMeasurement)
            }
        }
        return results
    }

    private static func report(_ result: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    private static func write(_ results: [[String: Any]]) throws {
        if let output = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) {
            try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: output))
        }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }

    private static func verify(route: [MoveDirection], level: MazeLevel, position: GridCell, painted: Set<GridCell>) {
        precondition(MazeSolver.covers(route, from: position, painted: painted, in: level.openCells),
                     "The native route must finish exactly on its last move")
    }
}
