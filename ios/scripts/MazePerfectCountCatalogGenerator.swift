import Foundation

/// Reproduce with `swift run --package-path ios/EnginePackage -c release
/// MazePerfectCountCatalogGenerator`; pass --verify or --check for saved proofs.
/// Use --regenerate-changed after intentionally changing the seed catalog to retain
/// matching proofs and natively reprove only changed boards. Geometry drift is
/// rejected by every other mode; all 1,000 boards must have unique cell shapes.
package enum MazePerfectCountCatalogGenerator {
    private typealias Grid = MazeCatalogGrid
    private static let levelCount = Grid.levelCount

    private struct Proof: Codable, Sendable {
        let number: Int
        let grid: Grid
        let minimumMoves: Int
        let route: [MoveDirection]
    }

    private struct Artifact: Codable {
        let schemaVersion: Int
        let catalog: String
        let coordinateEncoding: String
        let proofMethod: String
        let entries: [Proof]

        init(entries: [Proof]) {
            schemaVersion = 1
            catalog = Grid.catalog
            coordinateEncoding = Grid.coordinateEncoding
            proofMethod = "CPrismOptimizer exact native optimum; complete route independently replayed on the raw grid"
            self.entries = entries.sorted { $0.number < $1.number }
        }
    }

    private struct Solved: Sendable {
        let proof: Proof
        let seconds: Double
    }

    private struct CatalogError: Error, CustomStringConvertible {
        let description: String
    }

    package static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.isEmpty || arguments == ["--verify"] || arguments == ["--check"]
                || arguments == ["--regenerate-changed"] else {
            throw CatalogError(description: "Usage: MazePerfectCountCatalogGenerator [--verify|--check|--regenerate-changed]")
        }
        let regenerateChanged = arguments == ["--regenerate-changed"]
        let checking = arguments == ["--check"]
        let verifying = checking || arguments == ["--verify"]
        let ios = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
        let proofURL = ios.appendingPathComponent("Validation/PerfectCounts/classic-1-1000.json")
        let swiftURL = ios.appendingPathComponent("PrismRoll/Core/MazePerfectMoveCatalog+Generated.swift")
        let clock = ContinuousClock()
        let started = clock.now
        var levels: [MazeLevel] = []
        var shapes: Set<[Int]> = []
        for number in 1...levelCount {
            // Rebuild from the seeds even when the app has a bundled board.
            // Otherwise a stale catalog could validate its own geometry.
            let level = MazeLevel.generateProcedural(number: number, mode: .endless,
                difficultyNumber: number, variation: MazeClassicBoardSeeds.variation(for: number))
            levels.append(level)
            guard shapes.insert(Grid(level).shape).inserted else {
                throw CatalogError(description: "Repeated Classic shape at level \(number). Regenerate the seed catalog first.")
            }
            if number.isMultiple(of: 100) { progress("Prepared current geometry for \(number)/\(levelCount) levels") }
        }

        var saved: [Int: Proof] = [:]
        if FileManager.default.fileExists(atPath: proofURL.path) {
            let artifact = try JSONDecoder().decode(Artifact.self, from: Data(contentsOf: proofURL))
            guard artifact.schemaVersion == 1, artifact.catalog == Grid.catalog,
                  artifact.coordinateEncoding == Grid.coordinateEncoding else {
                throw CatalogError(description: "Unsupported saved proof schema")
            }
            var loadedNumbers: Set<Int> = []
            for proof in artifact.entries {
                guard (1...levelCount).contains(proof.number), loadedNumbers.insert(proof.number).inserted else {
                    throw CatalogError(description: "Invalid or duplicate saved level identity \(proof.number)")
                }
                if proof.grid != Grid(levels[proof.number - 1]) {
                    guard regenerateChanged else {
                        throw CatalogError(description: "Saved proof geometry mismatch for level \(proof.number); use --regenerate-changed only for an intentional catalog change")
                    }
                    continue
                }
                try verify(proof, level: levels[proof.number - 1])
                saved[proof.number] = proof
            }
            progress("Validated \(saved.count) saved routes against current generated grids")
        } else if verifying {
            throw CatalogError(description: "No saved proof artifact at \(proofURL.path)")
        }

        if !verifying {
            // Every shape is unique, so each missing level needs exactly one proof.
            let jobs = levels.filter { saved[$0.number] == nil }
            progress("Solving \(jobs.count) grids with two native workers. Each proof is checkpointed.")
            try await withThrowingTaskGroup(of: Solved.self) { group in
                var pending = jobs.makeIterator()
                for _ in 0..<2 {
                    if let level = pending.next() { group.addTask { try solve(level) } }
                }
                while let solved = try await group.next() {
                    let proof = solved.proof
                    saved[proof.number] = proof
                    try save(saved, to: proofURL)
                    progress(String(format: "Proved level %d in %d moves (%.3fs). Saved %d/%d levels.",
                                    proof.number, proof.minimumMoves, solved.seconds, saved.count, levelCount))
                    if let level = pending.next() { group.addTask { try solve(level) } }
                }
            }
        }

        guard saved.count == levelCount else {
            throw CatalogError(description: "Expected all \(levelCount) proofs, found \(saved.count)")
        }
        if checking || !verifying {
            let generated = generatedSwift(saved.values.sorted { $0.number < $1.number }, levels: levels)
            if checking {
                guard try String(contentsOf: swiftURL, encoding: .utf8) == generated else {
                    throw CatalogError(description: "Generated Swift does not match the complete saved proof artifact")
                }
            } else {
                try save(saved, to: proofURL)
                try Data(generated.utf8).write(to: swiftURL, options: .atomic)
            }
        }
        let elapsed = seconds(started.duration(to: clock.now))
        progress(String(format: "%@ all %d exact counts and legal completing routes in %.3fs",
                        verifying ? "Verified" : "Generated", levelCount, elapsed))
    }

    private static func solve(_ level: MazeLevel) throws -> Solved {
        let clock = ContinuousClock()
        let started = clock.now
        // Deliberately bypass MazePerfectMoveCatalog, MazeOptimality and every
        // cache: a new persisted number must come from an actual native proof.
        let result = MazeNativeOptimizer.solve(level: level, isCancelled: { Task.isCancelled })
        guard case let .optimal(minimum, route) = result else {
            throw CatalogError(description: "No exact native proof for level \(level.number): \(result)")
        }
        let proof = Proof(number: level.number, grid: Grid(level), minimumMoves: minimum, route: route)
        try verify(proof, level: level)
        return Solved(proof: proof, seconds: seconds(started.duration(to: clock.now)))
    }

    private static func verify(_ proof: Proof, level: MazeLevel) throws {
        guard proof.number == level.number, proof.route.count == proof.minimumMoves else {
            throw CatalogError(description: "Invalid count or level number for level \(proof.number)")
        }
        var position = level.start
        var painted: Set<GridCell> = [position]
        // Literal slides intentionally do not call MazeSolver.path or the
        // native graph/reconstruction, keeping this replay independent.
        for direction in proof.route {
            guard painted != level.openCells else {
                throw CatalogError(description: "Proof continues after completion at level \(proof.number)")
            }
            let delta: (row: Int, column: Int)
            switch direction {
            case .up: delta = (-1, 0)
            case .down: delta = (1, 0)
            case .left: delta = (0, -1)
            case .right: delta = (0, 1)
            }
            let before = position
            while true {
                let next = GridCell(row: position.row + delta.row, column: position.column + delta.column)
                guard level.openCells.contains(next) else { break }
                position = next
                painted.insert(next)
            }
            guard position != before else {
                throw CatalogError(description: "Blocked swipe in proof for level \(proof.number)")
            }
        }
        guard painted == level.openCells else {
            throw CatalogError(description: "Incomplete proof route for level \(proof.number)")
        }
    }

    private static func save(_ proofs: [Int: Proof], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(Artifact(entries: Array(proofs.values))).write(to: url, options: .atomic)
    }

    private static func generatedSwift(_ proofs: [Proof], levels: [MazeLevel]) -> String {
        var lines = [
            "// Generated by MazePerfectCountCatalogGenerator. Do not edit counts or routes by hand.",
            "// Exact native proofs and independently replayable routes:",
            "// ios/Validation/PerfectCounts/classic-1-1000.json",
            "extension MazePerfectMoveCatalog {",
            "    static let entries: [Entry] = ["
        ]
        for proof in proofs {
            var masks = [UInt64](repeating: 0, count: 4)
            for index in proof.grid.openCells { masks[index / 64] |= UInt64(1) << (index % 64) }
            let fields = ["width: \(proof.grid.width)", "height: \(proof.grid.height)",
                          "startIndex: \(proof.grid.startIndex)"]
                + masks.enumerated().map { "mask\($0.offset): 0x\(String($0.element, radix: 16))" }
                + ["minimumMoves: \(proof.minimumMoves)"]
            lines.append("        Entry(\(fields.joined(separator: ", "))), // Level \(proof.number)")
        }
        lines += ["    ]", ""]
        lines += packedRoutes(proofs.map(\.route), includeLength: false)
        // The original seeded solutions are also used for gameplay and saved
        // runs. They can be longer than the independently proved routes.
        lines += ["", "    // Seeded gameplay solutions, each prefixed with its length."]
        lines += packedRoutes(levels.map(\.solution), includeLength: true)
        lines += ["}", ""]
        return lines.joined(separator: "\n")
    }

    // Four directions per byte, earliest in the low bits. Only the proved
    // routes already have their lengths in the geometry table.
    private static func packedRoutes(_ solutions: [[MoveDirection]], includeLength: Bool) -> [String] {
        let prefix = includeLength ? 1 : 0
        let stride = prefix + ((solutions.map(\.count).max() ?? 0) + 3) / 4
        var routes = Data(count: stride * solutions.count)
        for (index, solution) in solutions.enumerated() {
            if includeLength { routes[index * stride] = UInt8(solution.count) }
            for (move, direction) in solution.enumerated() {
                let code: UInt8 = switch direction {
                case .up: 0
                case .down: 1
                case .left: 2
                case .right: 3
                }
                routes[index * stride + prefix + move / 4] |= code << (2 * (move % 4))
            }
        }
        let strideName = includeLength ? "solutionStride" : "routeStride"
        let dataName = includeLength ? "encodedSolutions" : "encodedRoutes"
        var lines = ["    static let \(strideName) = \(stride)", "    static let \(dataName) = \"\"\""]
        let encoded = routes.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        lines += encoded.split(separator: "\n").map { "        \($0)" }
        lines.append("        \"\"\"")
        return lines
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    private static func progress(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
