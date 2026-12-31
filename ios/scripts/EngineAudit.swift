import CryptoKit
import Foundation

package enum EngineAudit {
    private struct Board {
        let mode: GameMode
        let geometry: String
        let perimeter: Bool
        let moves, tiles, coins, bytes: Int
        let milliseconds: Double
        let replan, budget: Double?
    }

    private struct Section: Encodable {
        let range: String
        let boards, distinctBoardGeometryAndStart, perimeterBoards: Int
        let solutionMovesMin, solutionMovesMedian, solutionMovesMax: Int
        let paintableTilesMin, paintableTilesMedian, paintableTilesMax: Int
    }

    private struct Daily: Encodable {
        let boardsVerified, distinctGeometryAndStart: Int
        let generationMilliseconds: [String: Double]
        let loginCoins, completionCoins, loginStreak, completionStreak: Int
    }

    private struct Milestones: Encodable {
        let claimedIds: [String]
        let rewardCoins, verified, advancingTracks: Int
    }

    private struct Report: Encodable {
        let build = "swiftc -O", os = ProcessInfo.processInfo.operatingSystemVersionString
        let modes = GameMode.allCases
        let canonicalFingerprint: String
        let totalBoardsVerified, distinctBoardGeometryAndStartOverall: Int
        let generationMilliseconds: [String: Double]
        let generationMillisecondsByMode: [String: [String: Double]]
        let deviationAndHintReplanMilliseconds: [String: Double]
        let runSaveBytesMedian, runSaveBytesMax: Int
        let ranges: [Section]
        let challengeDifficulty: [[String: Int]]
        let timedBudgetSeconds: [String: Double]
        let coinBoardsVerified, collectibleTilesVerified: Int
        let progress_bytes_after_10000_completions_5000_bonuses: Int
        let dailyChallenges: Daily
        let milestones: Milestones
    }

    package static func main() throws {
        let fingerprintLevels = [1, 2, 5, 10, 26, 100, 1_000_000, Int.max]
        let canonical = fingerprintLevels.flatMap { number in
            GameMode.allCases.map { mode in
                let level = MazeLevel.generate(number: number, mode: mode)
                return "\(number):\(mode.rawValue):\(signature(level)):"
                    + level.solution.map(\.rawValue).joined(separator: ",")
                    + ":\(level.moveLimit ?? -1):\(level.timeLimit ?? -1):"
                    + coordinates(level.coinCells)
            }
        }.joined(separator: "\n")
        let fingerprint = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        if CommandLine.arguments.contains("--fingerprint-only") {
            print(fingerprint)
            return
        }

        var boards: [Board] = []
        let ranges = [
            ("levels_1_through_1000", 1...1_000),
            ("levels_1000000_through_1000999", 1_000_000...1_000_999),
            ("highest_1000_integer_levels", (Int.max - 999)...Int.max)
        ]
        let sections = try ranges.map { name, numbers in
            let sample = try numbers.flatMap { number in
                try GameMode.allCases.map { try audit(number, mode: $0) }
            }
            boards += sample
            let solutions = distribution(sample.map(\.moves))
            let floors = distribution(sample.map(\.tiles))
            return Section(
                range: name, boards: sample.count,
                distinctBoardGeometryAndStart: Set(sample.map(\.geometry)).count, perimeterBoards: sample.filter(\.perimeter).count,
                solutionMovesMin: solutions.min, solutionMovesMedian: solutions.median, solutionMovesMax: solutions.max,
                paintableTilesMin: floors.min, paintableTilesMedian: floors.median, paintableTilesMax: floors.max
            )
        }

        let challengeDifficulty = (1...25).map { number -> [String: Int] in
            let level = MazeLevel.generate(number: number, mode: .challenge)
            guard let limit = level.moveLimit else { preconditionFailure("Challenge has no move budget") }
            let shortest = shortestSolution(level, search: .audit)
            return [
                "level": number, "width": level.width, "height": level.height,
                "paintable_tiles": level.openCells.count, "known_solution": level.solution.count,
                "move_limit": limit, "exact_shortest_solution": shortest.minimum ?? -1,
                "exact_search_states": shortest.states
            ]
        }

        let byMode = Dictionary(grouping: boards) { $0.mode.rawValue }
        let sizes = distribution(boards.map(\.bytes))
        let report = try Report(
            canonicalFingerprint: fingerprint, totalBoardsVerified: boards.count,
            distinctBoardGeometryAndStartOverall: Set(boards.map(\.geometry)).count,
            generationMilliseconds: statistics(boards.map(\.milliseconds)),
            generationMillisecondsByMode: byMode.mapValues { statistics($0.map(\.milliseconds)) },
            deviationAndHintReplanMilliseconds: statistics(boards.compactMap(\.replan)),
            runSaveBytesMedian: sizes.median, runSaveBytesMax: sizes.max,
            ranges: sections, challengeDifficulty: challengeDifficulty, timedBudgetSeconds: statistics(boards.compactMap(\.budget)),
            coinBoardsVerified: boards.filter { $0.coins > 0 }.count, collectibleTilesVerified: boards.reduce(0) { $0 + $1.coins },
            progress_bytes_after_10000_completions_5000_bonuses: auditHistory(),
            dailyChallenges: auditDailyChallenges(), milestones: auditMilestones()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
    }

    private static func audit(_ number: Int, mode: GameMode) throws -> Board {
        let before = ProcessInfo.processInfo.systemUptime
        let level = MazeLevel.generate(number: number, mode: mode)
        let elapsed = (ProcessInfo.processInfo.systemUptime - before) * 1_000
        precondition(MazeSolver.isFullyPlayable(openCells: level.openCells, start: level.start))
        if mode == .timed {
            guard let limit = level.timeLimit else { preconditionFailure("Timed board has no time budget") }
            precondition(level.moveLimit == nil && limit >= Double(level.solution.count * 2))
        } else { precondition(level.timeLimit == nil) }
        let coins = mode == .endless && number.isMultiple(of: 5) ? 3 : 0
        precondition(level.coinCells.count == coins)
        precondition(level.coinCells.isSubset(of: level.openCells) && !level.coinCells.contains(level.start))
        var run = completedRun(level)
        precondition(run.collectedCoinCells == level.coinCells)
        var progress = ProgressData()
        precondition(progress.awardCollectedCoins(for: run) == coins * MazeLevel.coinValue)
        precondition(progress.awardCollectedCoins(for: run) == 0)
        progress = try roundTrip(progress).value

        run.reset()
        guard let opening = run.hintDirection else { preconditionFailure("Missing opening hint") }
        run.move(opening)
        var (restored, bytes) = try roundTrip(run)
        while let hint = restored.hintDirection { restored.move(hint) }
        precondition(restored.isComplete && progress.awardCollectedCoins(for: restored) == 0)

        // A deviation forces the recovery planner to find a fresh route.
        let replan = MoveDirection.allCases.first {
            $0 != run.hintDirection && !MazeSolver.path(from: run.position, direction: $0, in: level.openCells).isEmpty
        }.map { deviation in
            let start = ProcessInfo.processInfo.systemUptime
            run.move(deviation)
            return (ProcessInfo.processInfo.systemUptime - start) * 1_000
        }
        return Board(mode: mode, geometry: signature(level), perimeter: isPerimeter(level), moves: level.solution.count,
                     tiles: level.openCells.count, coins: coins, bytes: bytes, milliseconds: elapsed, replan: replan, budget: level.timeLimit)
    }

    private static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> (value: T, bytes: Int) {
        let data = try JSONEncoder().encode(value)
        let restored = try JSONDecoder().decode(T.self, from: data)
        precondition(restored == value)
        return (restored, data.count)
    }

    private static func auditHistory() throws -> Int {
        var progress = ProgressData()
        let template = MazeLevel.generate(number: 1, mode: .endless)
        for number in 1...10_000 {
            let level = MazeLevel(number: number, mode: .endless, width: template.width,
                                  height: template.height, openCells: template.openCells,
                                  start: template.start, solution: template.solution, moveLimit: nil)
            progress.completeLevel(level)
            if number.isMultiple(of: 2) { progress.claimAdBonus(level: level) }
        }
        return try roundTrip(progress).bytes
    }

    @discardableResult
    static func completedRun(_ level: MazeLevel) -> MazeRun {
        var run = MazeRun(level: level)
        for move in level.solution { precondition(!run.move(move).isEmpty) }
        precondition(run.isComplete && !run.isFailed)
        return run
    }

    private static func auditDailyChallenges() throws -> Daily {
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: "America/Los_Angeles") else { preconditionFailure("Missing Pacific time zone") }
        calendar.timeZone = zone
        guard let first = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))
        else { preconditionFailure("Invalid start of audit year") }
        var progress = ProgressData()
        var identifiers: Set<String> = []
        var geometries: Set<String> = []
        var timings: [Double] = []
        var loginCoins = 0
        var challengeCoins = 0
        for offset in 0..<365 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { preconditionFailure("Invalid daily date") }
            let before = ProcessInfo.processInfo.systemUptime
            let challenge = DailyChallenge.generate(for: date, calendar: calendar)
            timings.append((ProcessInfo.processInfo.systemUptime - before) * 1_000)
            precondition(identifiers.insert(challenge.id).inserted && challenge.level.coinCells.isEmpty)
            geometries.insert(signature(challenge.level))
            completedRun(challenge.level)
            let reward = progress.completeDailyChallenge(challenge, at: date, calendar: calendar)
            precondition(reward == 100)
            challengeCoins += reward
            precondition(progress.completeDailyChallenge(challenge, at: date, calendar: calendar) == 0)
            let login = progress.claimDailyReward(at: date, calendar: calendar)
            precondition(login == 25 + 5 * min(offset, 6))
            loginCoins += login
            precondition(progress.claimDailyReward(at: date, calendar: calendar) == 0)
            let restored = try roundTrip(progress).value
            precondition(restored.hasCompletedDailyChallenge(challenge))
        }
        precondition(progress.dailyStreak == 365 && progress.dailyChallengeStreak == 365)
        precondition(progress.completedLevels == 0 && progress.challengeLevel == 1)
        return Daily(boardsVerified: identifiers.count, distinctGeometryAndStart: geometries.count,
                     generationMilliseconds: statistics(timings), loginCoins: loginCoins, completionCoins: challengeCoins,
                     loginStreak: progress.dailyStreak, completionStreak: progress.dailyChallengeStreak)
    }

    private static func auditMilestones() throws -> Milestones {
        var progress = ProgressData()
        for milestone in progress.currentMilestones { precondition(progress.claimMilestone(id: milestone.id) == 0) }
        for number in 1...25 { progress.completeLevel(.generate(number: number, mode: .endless)) }
        for number in 1...10 { progress.completeLevel(.generate(number: number, mode: .timed)) }
        for number in stride(from: 5, through: 25, by: 5) {
            let level = MazeLevel.generate(number: number, mode: .endless)
            progress.awardCollectedCoins(for: completedRun(level))
        }
        progress.points = 0
        var coins = 0
        var claims: [String] = []
        while let milestone = progress.currentMilestones.first(where: { $0.isComplete(in: progress) }) {
            let reward = progress.claimMilestone(id: milestone.id)
            precondition(reward == milestone.reward)
            coins += reward
            claims.append(milestone.id)
            precondition(progress.claimMilestone(id: milestone.id) == 0)
        }
        precondition(progress.currentMilestones.count == 3)
        precondition(progress.currentMilestones.first?.target == 50)
        precondition(Set(claims) == ["first-five", "twenty-five", "timed-ten", "coins:0"])
        precondition(coins == 575)
        var restored = try roundTrip(progress).value
        for id in claims { precondition(restored.claimMilestone(id: id) == 0) }
        return Milestones(claimedIds: progress.claimedMilestoneIDs.sorted(), rewardCoins: coins,
                          verified: claims.count, advancingTracks: progress.currentMilestones.count)
    }

    static func coordinates(_ cells: Set<GridCell>) -> String {
        cells.sorted().map { "\($0.row),\($0.column)" }.joined(separator: ";")
    }

    private static func signature(_ level: MazeLevel) -> String {
        "\(level.width)x\(level.height):\(level.start.row),\(level.start.column):\(coordinates(level.openCells))"
    }

    static func isPerimeter(_ level: MazeLevel) -> Bool {
        level.openCells.count == 2 * level.width + 2 * level.height - 4
            && level.openCells.allSatisfy {
                $0.row == 0 || $0.column == 0 || $0.row == level.height - 1 || $0.column == level.width - 1
            }
    }

    private static func distribution(_ values: [Int]) -> (min: Int, median: Int, max: Int) {
        let sorted = values.sorted()
        let last = sorted.count - 1
        return (sorted[0], sorted[last / 2], sorted[last])
    }

    static func statistics(_ values: [Double]) -> [String: Double] {
        let sorted = values.sorted()
        func sample(_ fraction: Double) -> Double { sorted[Int(Double(sorted.count - 1) * fraction)] }
        return ["min": sample(0), "median": sample(0.5), "p95": sample(0.95), "p99": sample(0.99), "max": sample(1)]
    }

    enum Search: Equatable {
        case audit
        case difficulty(lowerBound: Int, cellLimit: Int, stateLimit: Int)
    }

    enum SearchStatus: String, Encodable {
        case exact, cellLimit = "cell-limit", stateLimit = "state-limit"
    }

    struct SearchResult {
        let status: SearchStatus
        let lowerBound, states: Int
        var minimum: Int? { status == .exact ? lowerBound : nil }
    }

    private struct SearchState: Hashable {
        let position: Int
        let painted: UInt64
    }

    /// Independent raw-grid BFS. The audit counts states when a solution leaves
    /// the queue. The difficulty benchmark stops as soon as one is discovered.
    static func shortestSolution(_ level: MazeLevel, search: Search) -> SearchResult {
        let (lowerBound, cellLimit, stateLimit) = switch search {
        case .audit: (0, 63, 250_000)
        case let .difficulty(bound, cells, states): (bound, cells, states)
        }
        let cells = level.openCells.sorted()
        guard cells.count <= cellLimit else { return SearchResult(status: .cellLimit, lowerBound: lowerBound, states: 0) }
        let indices = Dictionary(uniqueKeysWithValues: cells.enumerated().map { ($0.element, $0.offset) })
        let transitions = cells.indices.map { index in
            MoveDirection.allCases.compactMap { direction -> (position: Int, mask: UInt64)? in
                var cursor = index
                var mask: UInt64 = 0
                while let next = indices[cells[cursor].neighbor(in: direction)] {
                    cursor = next
                    mask |= UInt64(1) << next
                }
                return mask == 0 ? nil : (cursor, mask)
            }
        }
        guard let origin = indices[level.start] else { preconditionFailure("Start is outside the puzzle") }
        let start = SearchState(position: origin, painted: UInt64(1) << origin)
        let allPainted = (UInt64(1) << cells.count) - 1
        var queue = [(state: start, depth: 0)]
        var seen: Set<SearchState> = [start]
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            if item.state.painted == allPainted {
                return SearchResult(status: .exact, lowerBound: item.depth, states: seen.count)
            }
            for transition in transitions[item.state.position] {
                let next = SearchState(position: transition.position, painted: item.state.painted | transition.mask)
                if next.painted == allPainted, search != .audit {
                    precondition(item.depth + 1 >= lowerBound, "Invalid independent bound")
                    return SearchResult(status: .exact, lowerBound: item.depth + 1, states: seen.count)
                }
                if seen.insert(next).inserted { queue.append((next, item.depth + 1)) }
                if seen.count >= stateLimit {
                    return SearchResult(status: .stateLimit, lowerBound: max(lowerBound, item.depth + 1), states: seen.count)
                }
            }
        }
        preconditionFailure("Validated board has no covering solution")
    }
}
