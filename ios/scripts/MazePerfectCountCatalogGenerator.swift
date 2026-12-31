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

    private typealias CatalogError = Grid.CatalogError
    private typealias Solved = (proof: Proof, seconds: Double)

    private enum Command: String {
        case generate, check = "--check", verify = "--verify", regenerateChanged = "--regenerate-changed"

        init(_ arguments: ArraySlice<String>) throws {
            if arguments.isEmpty { self = .generate; return }
            guard arguments.count == 1, let flag = arguments.first,
                  let command = Self(rawValue: flag), command != .generate else {
                throw CatalogError("Usage: MazePerfectCountCatalogGenerator [--verify|--check|--regenerate-changed]")
            }
            self = command
        }

        var writes: Bool { self == .generate || self == .regenerateChanged }
    }

    package static func main() async throws {
        let command = try Command(CommandLine.arguments.dropFirst())
        let proofURL = Grid.ios.appendingPathComponent("Validation/PerfectCounts/classic-1-1000.json")
        let swiftURL = Grid.ios.appendingPathComponent("PrismRoll/Core/MazePerfectMoveCatalog+Generated.swift")
        let started = ContinuousClock.now
        // Regenerate from seeds so a stale catalog cannot validate its own geometry.
        var shapes: Set<[Int]> = []
        let levels = try (1...levelCount).map { number in
            let level = MazeLevel.generateProcedural(number: number, mode: .endless,
                difficultyNumber: number, variation: MazeClassicBoardSeeds.variation(for: number))
            guard shapes.insert(Grid(level).shape).inserted else {
                throw CatalogError("Repeated Classic shape at level \(number). Regenerate the seed catalog first.")
            }
            if number.isMultiple(of: 100) { Grid.progress("Prepared current geometry for \(number)/\(levelCount) levels") }
            return level
        }
        var proofs = try load(proofURL, command: command, levels: levels)
        if command.writes {
            let jobs = levels.filter { proofs[$0.number] == nil }
            Grid.progress("Solving \(jobs.count) grids with two native workers. Each proof is checkpointed.")
            try await withThrowingTaskGroup(of: Solved.self) { group in
                for level in jobs.prefix(2) { group.addTask { try solve(level) } }
                var pending = jobs.dropFirst(2).makeIterator()
                while let (proof, seconds) = try await group.next() {
                    proofs[proof.number] = proof
                    try save(proofs, to: proofURL)
                    Grid.progress(String(format: "Proved level %d in %d moves (%.3fs). Saved %d/%d levels.",
                                         proof.number, proof.minimumMoves, seconds, proofs.count, levelCount))
                    if let level = pending.next() { group.addTask { try solve(level) } }
                }
            }
        }
        guard proofs.count == levelCount else {
            throw CatalogError("Expected all \(levelCount) proofs, found \(proofs.count)")
        }
        if command != .verify {
            let generated = generatedSwift(proofs.values.sorted { $0.number < $1.number }, levels: levels)
            if command.writes {
                try save(proofs, to: proofURL)
                try Grid.write(Data(generated.utf8), to: swiftURL)
            } else if try String(contentsOf: swiftURL, encoding: .utf8) != generated {
                throw CatalogError("Generated Swift does not match the complete saved proof artifact")
            }
        }
        Grid.progress(String(format: "%@ all %d exact counts and legal completing routes in %.3fs",
                             command.writes ? "Generated" : "Verified", levelCount, started.duration(to: .now) / .seconds(1)))
    }

    private static func load(_ url: URL, command: Command, levels: [MazeLevel]) throws -> [Int: Proof] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            guard command.writes else { throw CatalogError("No saved proof artifact at \(url.path)") }
            return [:]
        }
        var saved: [Int: Proof] = [:]
        var numbers: Set<Int> = []
        for proof in try Grid.Artifact<Proof>.loadProofs(from: url) {
            guard (1...levelCount).contains(proof.number), numbers.insert(proof.number).inserted else {
                throw CatalogError("Invalid or duplicate saved level identity \(proof.number)")
            }
            let level = levels[proof.number - 1]
            if proof.grid != Grid(level) {
                guard command == .regenerateChanged else {
                    throw CatalogError("Saved proof geometry mismatch for level \(proof.number); use --regenerate-changed only for an intentional catalog change")
                }
                continue
            }
            try verify(proof, level: level)
            saved[proof.number] = proof
        }
        Grid.progress("Validated \(saved.count) saved routes against current generated grids")
        return saved
    }

    private static func solve(_ level: MazeLevel) throws -> Solved {
        let started = ContinuousClock.now
        // Deliberately bypass MazePerfectMoveCatalog, MazeOptimality and every
        // cache: a new persisted number must come from an actual native proof.
        let result = MazeNativeOptimizer.solve(level: level, isCancelled: { Task.isCancelled })
        guard case let .optimal(route) = result else {
            throw CatalogError("No exact native proof for level \(level.number): \(result)")
        }
        let proof = Proof(number: level.number, grid: Grid(level), minimumMoves: route.count, route: route)
        try verify(proof, level: level)
        return (proof, started.duration(to: .now) / .seconds(1))
    }

    private static func verify(_ proof: Proof, level: MazeLevel) throws {
        guard proof.number == level.number, proof.route.count == proof.minimumMoves else {
            throw CatalogError("Invalid count or level number for level \(proof.number)")
        }
        var position = level.start
        var painted: Set<GridCell> = [position]
        // Literal slides intentionally do not call MazeSolver.path or the
        // native graph/reconstruction, keeping this replay independent.
        for direction in proof.route {
            guard painted != level.openCells else {
                throw CatalogError("Proof continues after completion at level \(proof.number)")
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
                throw CatalogError("Blocked swipe in proof for level \(proof.number)")
            }
        }
        guard painted == level.openCells else {
            throw CatalogError("Incomplete proof route for level \(proof.number)")
        }
    }

    private static func save(_ proofs: [Int: Proof], to url: URL) throws {
        let method = "CPrismOptimizer exact native optimum; complete route independently replayed on the raw grid"
        let artifact = Grid.Artifact(proofMethod: method, entries: proofs.values.sorted { $0.number < $1.number })
        try Grid.write(artifact.encoded(), to: url)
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
                let code = UInt8(direction.slot)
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
}
