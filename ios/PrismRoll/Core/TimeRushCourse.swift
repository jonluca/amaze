import Foundation

/// Five increasingly complex mazes share one clock and the solo difficulty curve.
struct TimeRushCourse: Codable, Equatable, Sendable {
    static let stageCount = 5

    let number: Int
    let levels: [MazeLevel]
    let timeLimit: Double

    var mazeCount: Int { levels.count }

    static func generate(number: Int) -> TimeRushCourse {
        let number = max(1, number)
        let completed = (number - 1).multipliedReportingOverflow(by: stageCount)
        // Seed identity is separate from difficulty, so even saturated progression
        // produces five different boards without overflowing an Int.
        let seedBase = Int((UInt64(number) &* 0x52555348434F5552) & UInt64(Int.max - 7))
        var stages: [MazeLevel] = []
        for stage in 0..<stageCount {
            let next = completed.partialValue.addingReportingOverflow(stage + 1)
            let difficultyNumber = completed.overflow || next.overflow ? Int.max : next.partialValue
            var level = MazeLevel.generate(
                number: seedBase + stage + 1, mode: .timed, difficultyNumber: difficultyNumber
            )
            // Eight asymmetric orientations cannot be exhausted by four stages.
            for orientation in 0..<8 {
                guard stages.contains(where: { $0.openCells == level.openCells }) else { break }
                let board = MazeFallbackLayouts.make(size: level.width, orientation: orientation)
                level = MazeLevel(number: number, mode: .timed, width: level.width, height: level.height,
                    openCells: board.cells, start: board.start, solution: board.route, moveLimit: nil)
            }
            stages.append(level)
        }

        return paced(number: number, levels: stages)
    }

    /// Apply current pacing to a fresh attempt without changing its saved mazes.
    /// An active run keeps its own remaining clock until the player restarts.
    func retimed() -> TimeRushCourse {
        Self.paced(number: number, levels: levels)
    }

    private static func paced(number: Int, levels: [MazeLevel]) -> TimeRushCourse {
        // Replay the game rules to honor move limits and blocked swipes on saved courses.
        // Preserve the order of per-swipe additions before rounding to five seconds.
        let paintSeconds = 0.50 - min(0.15, Double(max(1, number) - 1) * 0.0075)
        var seconds = Double(levels.count) // One second to read each new board.
        for level in levels {
            var run = MazeRun(level: level)
            for direction in level.solution {
                guard !run.isComplete, !run.isFailed else { break }
                let before = run.painted.count
                guard !run.move(direction, recomputeFallbackHint: false).isEmpty else { continue }
                seconds += run.painted.count > before ? paintSeconds : 0.16
            }
        }
        let limit = max(5, ceil(seconds / 5) * 5)
        let updated = levels.map { level in
            MazeLevel(number: number, mode: level.mode, width: level.width, height: level.height,
                openCells: level.openCells, start: level.start, solution: level.solution,
                moveLimit: level.moveLimit, timeLimit: limit, coinCells: level.coinCells)
        }
        return TimeRushCourse(number: number, levels: updated, timeLimit: limit)
    }
}
