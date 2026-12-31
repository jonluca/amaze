import Foundation

struct GameSnapshot: Codable, Equatable {
    var progress: ProgressData
    var runs: [String: MazeRun]
    var clocks: [String: TimedRunState]
    var mode: GameMode
    var dailyRun: MazeRun?
    var dailyID: String?
    var dailyActive: Bool
    var themeID: String
    var timeRushSession: TimeRushSession? = nil
    var pendingCompletions: [PendingCompletion]? = nil

    /// Only changed grids lose paint. Purchased moves and time survive a catalog update.
    mutating func refreshBoards(for daily: DailyChallenge) {
        if dailyID != daily.id {
            dailyRun = nil
            dailyActive = false
        }
        for mode in [GameMode.endless, .challenge] {
            guard let run = runs[mode.rawValue] else { continue }
            let level = MazeLevel.generate(number: run.level.number, mode: mode)
            guard run.level.mode != mode || !run.level.hasSameGrid(as: level) else { continue }
            var fresh = MazeRun(level: level)
            fresh.grantExtraMoves(count: run.extraMovesGranted)
            runs[mode.rawValue] = fresh
            clocks[mode.rawValue] = nil
        }
        guard let session = timeRushSession, session.isValid else { return }
        let course = TimeRushCourse.generate(number: session.course.number)
        guard !zip(session.course.levels, course.levels).allSatisfy({ $0.hasSameGrid(as: $1) }) else { return }
        let extensions = max(0, clocks[GameMode.timed.rawValue]?.rewardedExtensions ?? 0)
        timeRushSession = TimeRushSession(course: course)
        runs[GameMode.timed.rawValue] = MazeRun(level: course.levels[0])
        clocks[GameMode.timed.rawValue] = TimedRunState(remainingSeconds: course.timeLimit + Double(extensions) * 30,
                                                      rewardedExtensions: extensions)
    }

    mutating func start(number: Int) -> (MazeRun, TimedRunState?) {
        if mode == .timed { return start(.generate(number: number)) }
        return (MazeRun(level: .generate(number: number, mode: mode)), nil)
    }

    mutating func start(_ course: TimeRushCourse) -> (MazeRun, TimedRunState) {
        timeRushSession = TimeRushSession(course: course)
        return (MazeRun(level: course.levels[0]), Self.clock(for: course))
    }

    /// Picking a completed level in Levels replays it. Switching tabs or modes keeps the result.
    mutating func resume(unlocked: Int, number: Int? = nil) -> (MazeRun, TimedRunState?) {
        guard let run = runs[mode.rawValue], number == nil || run.level.number == number else {
            return start(number: number ?? unlocked)
        }
        guard mode == .timed else {
            if number != nil, run.isComplete { return start(number: run.level.number) }
            return (run, nil)
        }
        guard let session = timeRushSession, session.isValid, run.level == session.currentLevel,
              number == nil || !run.isComplete || session.stageIndex + 1 < session.course.mazeCount else {
            return start(number: run.level.number)
        }
        let clock = clocks[mode.rawValue] ?? Self.clock(for: session.course)
        guard session.stageIndex == 0, !clock.hasStarted, run.moves == 0, run.position == run.level.start,
              run.painted == [run.level.start], run.extraMovesGranted == 0 else { return (run, clock) }
        let course = session.course.retimed()
        guard course != session.course else { return (run, clock) }
        // Only untouched courses adopt new pacing. Preserve any pre-start extension.
        var (fresh, retimed) = start(course)
        retimed.remainingSeconds += max(0, clock.remainingSeconds - Self.clock(for: session.course).remainingSeconds)
        retimed.rewardedExtensions = clock.rewardedExtensions
        return (fresh, retimed)
    }

    private static func clock(for course: TimeRushCourse) -> TimedRunState {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--short-timer") { return TimedRunState(remainingSeconds: 2) }
#endif
        return TimedRunState(remainingSeconds: course.timeLimit)
    }
}
