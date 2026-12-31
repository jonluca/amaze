#if canImport(UIKit)
import XCTest
@testable import PrismRoll

@MainActor
final class TimeRushSessionTests: XCTestCase {
    private lazy var uptime = GameClock()

    private func startRound(_ defaults: UserDefaults) -> GameStore {
        let store = makeDatedStore(defaults, uptime: uptime.now)
        store.switchMode(.timed)
        return store
    }

    func testFocusedPlayFinishesFiveMazesButPreviouslyAllowedSlowCadenceExpires() throws {
        let firstRoundMoves = try assertTimedCadence(number: 1, secondsPerSwipe: 0.35, completes: true)
        _ = try assertTimedCadence(number: 20, secondsPerSwipe: 0.25, completes: true)
        let slowMoves = try assertTimedCadence(number: 1, secondsPerSwipe: 0.8, completes: false)

        XCTAssertLessThan(slowMoves, firstRoundMoves)
        // The first swipe starts the clock; each later board takes one second
        // to read. This same executable route fit comfortably in the old 2:00.
        let slowFullCourseSeconds = Double(firstRoundMoves - 1) * 0.8 + 4
        XCTAssertLessThan(slowFullCourseSeconds, 120)
    }

    func testCourseUsesOneClockAcrossMazesAndExcludesSceneTransitionTime() throws {
        uptime.elapsed = 10
        let store = startRound(try makeGameDefaults())
        store.setPresentationReady(true, for: store.runID)
        let budget = try XCTUnwrap(store.clock?.remainingSeconds)
        XCTAssertGreaterThanOrEqual(store.timeRushMazeCount, 5)
        XCTAssertEqual(store.timeRushMazeNumber, 1)
        XCTAssertEqual(store.timeRushMazesCompleted, 0)
        uptime.tick(store, after: 100)
        XCTAssertEqual(store.clock?.remainingSeconds, budget)

        store.move(try XCTUnwrap(store.run.hintDirection))
        uptime.tick(store, after: 7.25)
        try completeMaze(store)
        let completedID = store.runID
        let remaining = try XCTUnwrap(store.clock?.remainingSeconds)
        XCTAssertEqual(remaining, budget - 7.25, accuracy: 0.001)
        XCTAssertTrue(store.isAwaitingTimeRushMaze)
        XCTAssertFalse(store.hasEnded)
        XCTAssertFalse(store.clockRunning)
        XCTAssertFalse(store.acceptsGameplayInput)
        XCTAssertEqual(store.timeRushMazesCompleted, 1)

        uptime.tick(store, after: 30)
        XCTAssertEqual(store.clock?.remainingSeconds, remaining)
        XCTAssertTrue(store.advanceTimeRushMaze(after: completedID))
        XCTAssertEqual(store.timeRushMazeNumber, 2)
        XCTAssertEqual(store.timeRushMazesCompleted, 1)
        XCTAssertFalse(store.clockRunning, "The next scene must be ready before the shared clock resumes")
        uptime.tick(store, after: 30)
        XCTAssertEqual(store.clock?.remainingSeconds, remaining)

        store.setPresentationReady(true, for: store.runID)
        XCTAssertTrue(store.clockRunning, "Only the first maze waits for its first swipe")
        uptime.tick(store, after: 0.75)
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), budget - 8, accuracy: 0.001)
    }

    func testOnlyMatchingSettledMazeCanAdvanceAndPreviousInputCannotReachNextMaze() throws {
        let store = startRound(try makeGameDefaults())
        XCTAssertFalse(store.advanceTimeRushMaze(after: store.runID))
        let previousInputID = store.inputID
        try completeMaze(store)
        let completedID = store.runID
        let completed = store.run
        store.move(.up, for: previousInputID)
        XCTAssertEqual(store.run, completed)
        XCTAssertNil(store.rewardHandler(for: .hint))
        XCTAssertNil(store.rewardHandler(for: .extraTime))
        XCTAssertFalse(store.advanceCompletedLevel(for: completedID), "A single maze must not skip the rest of its course")
        XCTAssertFalse(store.advanceTimeRushMaze(after: UUID()))
        XCTAssertTrue(store.advanceTimeRushMaze(after: completedID))
        let next = store.run
        XCTAssertNotEqual(store.runID, completedID)
        XCTAssertNotEqual(store.inputID, previousInputID)
        XCTAssertFalse(store.advanceTimeRushMaze(after: completedID))
        store.move(try XCTUnwrap(next.hintDirection), for: previousInputID)
        XCTAssertEqual(store.run, next)
        XCTAssertEqual(store.timeRushMazeNumber, 2)
    }

    func testPartialAndFailedCoursesDoNotAwardCompletionOrUnlockNextCourse() throws {
        let store = startRound(try makeGameDefaults())
        let balance = store.progress.points
        let initialCompletions = store.progress.completedLevels
        let firstMaze = store.run.level
        try completeMaze(store)
        XCTAssertEqual(store.earnedPoints, 0)
        XCTAssertEqual(store.progress.points, balance)
        XCTAssertEqual(store.progress.completedLevels, initialCompletions)
        XCTAssertEqual(store.progress.timedLevel, 1)
        XCTAssertFalse(store.progress.hasCompleted(firstMaze))
        XCTAssertFalse(store.canClaimAdBonus)
        store.claimAdBonus(for: firstMaze)
        XCTAssertEqual(store.progress.points, balance)

        XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID))
        uptime.tick(store, after: 1_000)
        XCTAssertTrue(store.isFailed)
        XCTAssertTrue(store.hasEnded)
        XCTAssertEqual(store.timeRushMazesCompleted, 1)
        XCTAssertFalse(store.advanceTimeRushMaze(after: store.runID))
        XCTAssertFalse(store.advanceCompletedLevel(for: store.runID))
        XCTAssertEqual(store.progress.points, balance)
        XCTAssertEqual(store.progress.completedLevels, initialCompletions)
        XCTAssertEqual(store.progress.timedLevel, 1)
    }

    func testOnlyFinalMazeAwardsOneCoursePrizeAndBonusSurvivesAdvanceAndReplay() throws {
        let defaults = try makeGameDefaults()
        let store = startRound(defaults)
        try completeCourse(store)
        let completedID = store.runID
        let completedLevel = store.run.level
        XCTAssertTrue(store.hasEnded)
        XCTAssertFalse(store.isFailed)
        XCTAssertFalse(store.isAwaitingTimeRushMaze)
        XCTAssertEqual(store.timeRushMazesCompleted, store.timeRushMazeCount)
        XCTAssertEqual(store.earnedPoints, 50)
        XCTAssertEqual(store.progress.points, 50)
        XCTAssertEqual(store.progress.completedLevels, 1)
        XCTAssertEqual(store.progress.timedLevel, 2)
        XCTAssertTrue(store.canClaimAdBonus)
        XCTAssertFalse(store.advanceTimeRushMaze(after: completedID))
        XCTAssertTrue(store.advanceCompletedLevel(for: completedID))
        XCTAssertFalse(store.advanceCompletedLevel(for: completedID))
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertEqual(store.timeRushMazeNumber, 1)
        XCTAssertFalse(try XCTUnwrap(store.clock).hasStarted)
        let nextRun = store.run
        store.claimAdBonus(for: completedLevel)
        store.claimAdBonus(for: completedLevel)
        XCTAssertEqual(store.progress.points, 100)
        XCTAssertEqual(store.run, nextRun)

        store.openLevel(1)
        try completeCourse(store)
        XCTAssertEqual(store.earnedPoints, 0)
        XCTAssertEqual(store.progress.points, 100)
        XCTAssertEqual(store.progress.completedLevels, 1)
        XCTAssertFalse(store.canClaimAdBonus)
        let restored = makeDatedStore(defaults)
        XCTAssertEqual(restored.progress.points, 100)
        XCTAssertEqual(restored.progress.completedLevels, 1)
        XCTAssertTrue(restored.hasEnded)
        XCTAssertEqual(restored.timeRushMazesCompleted, restored.timeRushMazeCount)
        restored.claimAdBonus(for: completedLevel)
        XCTAssertEqual(restored.progress.points, 100)
    }

    func testReplayRestartsEntireCourseWithFreshClockAndRejectsOldCallbacks() throws {
        let store = startRound(try makeGameDefaults())
        let firstRun = store.run
        let budget = store.clock?.remainingSeconds
        try advanceMaze(store)
        let stageID = store.runID
        let reward = try XCTUnwrap(store.rewardHandler(for: .extraTime))
        reward(.video)
        store.replay()
        XCTAssertEqual(store.run, firstRun)
        XCTAssertEqual(store.timeRushMazeNumber, 1)
        XCTAssertEqual(store.timeRushMazesCompleted, 0)
        XCTAssertEqual(store.clock?.remainingSeconds, budget)
        XCTAssertEqual(store.clock?.rewardedExtensions, 0)
        XCTAssertFalse(try XCTUnwrap(store.clock).hasStarted)
        XCTAssertFalse(store.hasEnded)
        XCTAssertFalse(store.advanceTimeRushMaze(after: stageID))
        reward(.video)
        XCTAssertEqual(store.clock?.remainingSeconds, budget)
    }

    func testEarnedTimeRevivesSecondMazeOnceAndCarriesIntoThirdMaze() throws {
        let store = startRound(try makeGameDefaults())
        let previousReward = try XCTUnwrap(store.rewardHandler(for: .extraTime))
        try advanceMaze(store)
        let beforeStaleReward = store.clock
        previousReward(.video)
        XCTAssertEqual(store.clock, beforeStaleReward)
        uptime.tick(store, after: 1_000)
        XCTAssertTrue(store.isFailed)
        let expiredRun = store.run
        let reward = try XCTUnwrap(store.rewardHandler(for: .extraTime))
        store.beginReward()
        uptime.elapsed += 100
        reward(.video)
        reward(.video)
        XCTAssertEqual(store.clock?.remainingSeconds, 30)
        XCTAssertEqual(store.clock?.rewardedExtensions, 1)
        XCTAssertEqual(store.run, expiredRun)
        XCTAssertEqual(store.timeRushMazeNumber, 2)
        XCTAssertFalse(store.isFailed)
        XCTAssertFalse(store.clockRunning)
        store.finishReward()
        uptime.tick(store, after: 2.5)
        XCTAssertEqual(store.clock?.remainingSeconds, 27.5)
        try advanceMaze(store)
        XCTAssertEqual(store.timeRushMazeNumber, 3)
        XCTAssertEqual(store.clock?.remainingSeconds, 27.5)
        XCTAssertEqual(store.clock?.rewardedExtensions, 1)
        XCTAssertTrue(store.clockRunning)
        reward(.video)
        XCTAssertEqual(store.clock?.remainingSeconds, 27.5)
    }

    func testOpeningDifferentUnlockedCourseStartsAtFirstMazeWithItsOwnBudget() throws {
        let defaults = try makeGameDefaults()
        var progress = ProgressData()
        progress.timedLevel = 4
        defaults.set(try JSONEncoder().encode(progress), forKey: "prism.progress")
        let store = startRound(defaults)
        XCTAssertEqual(store.run.level.number, 4)
        try advanceMaze(store)
        try XCTUnwrap(store.rewardHandler(for: .extraTime))(.video)
        store.openLevel(2)
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertEqual(store.timeRushMazeNumber, 1)
        XCTAssertEqual(store.timeRushMazesCompleted, 0)
        XCTAssertEqual(store.run.moves, 0)
        XCTAssertFalse(try XCTUnwrap(store.clock).hasStarted)
        XCTAssertEqual(store.clock?.rewardedExtensions, 0)
        XCTAssertEqual(store.clock?.remainingSeconds, store.timeRushSession?.course.timeLimit)
        XCTAssertEqual(store.progress.timedLevel, 4)
    }

    func testJourneyAndRelaunchResumeExactStagePaintAndFractionalClock() throws {
        let defaults = try makeGameDefaults()
        let store = startRound(defaults)
        try advanceMaze(store)
        store.move(try XCTUnwrap(store.run.hintDirection))
        try XCTUnwrap(store.rewardHandler(for: .extraTime))(.video)
        uptime.elapsed += 2.25
        store.setActivity(visible: false)
        let savedRun = store.run
        let savedClock = store.clock
        let savedSession = store.timeRushSession
        uptime.elapsed += 1_000
        store.openLevel(1)
        assertRound(store, run: savedRun, session: savedSession, clock: savedClock)
        let restored = makeDatedStore(defaults, uptime: uptime.now)
        XCTAssertTrue(restored.isTimeRush)
        assertRound(restored, run: savedRun, session: savedSession, clock: savedClock)
        XCTAssertEqual(restored.timeRushMazeNumber, 2)
        XCTAssertEqual(restored.clock?.rewardedExtensions, 1)
    }

    func testExpiredSecondMazeStaysExpiredWhenOpenedFromJourneyOrRelaunched() throws {
        let defaults = try makeGameDefaults()
        let store = startRound(defaults)
        try advanceMaze(store)
        uptime.tick(store, after: 1_000)
        let expiredRun = store.run
        XCTAssertTrue(store.isFailed)
        store.openLevel(1)
        XCTAssertEqual(store.run, expiredRun)
        XCTAssertEqual(store.timeRushMazeNumber, 2)
        XCTAssertEqual(store.clock?.remainingSeconds, 0)
        XCTAssertTrue(store.isFailed)
        let restored = makeDatedStore(defaults, uptime: uptime.now)
        XCTAssertEqual(restored.run, expiredRun)
        XCTAssertEqual(restored.timeRushMazeNumber, 2)
        XCTAssertTrue(restored.isFailed)
    }

    func testActiveLegacyCourseKeepsExactTimerRewardsPaintAndStageOnRelaunch() throws {
        for stageIndex in [0, 2] {
            let defaults = try makeGameDefaults()
            let session = TimeRushSession(course: legacyCourse(), stageIndex: stageIndex)
            var run = MazeRun(level: session.currentLevel)
            run.move(try XCTUnwrap(run.hintDirection))
            let clock = TimedRunState(remainingSeconds: 347.25, hasStarted: true, rewardedExtensions: 2)
            let progress = preservedProgress()
            try saveTimedSnapshot(defaults, session: session, run: run, clock: clock, progress: progress)

            let restored = makeDatedStore(defaults)
            assertRound(restored, run: run, session: session, clock: clock)
            XCTAssertEqual(restored.timeRushMazeNumber, stageIndex + 1)
            XCTAssertEqual(restored.progress, progress)
            restored.switchMode(.endless)
            restored.switchMode(.timed)
            assertRound(restored, run: run, session: session, clock: clock)
        }
    }

    func testRestartLegacyCourseAdoptsTighterTimerWithoutRegeneratingItsMazes() throws {
        let defaults = try makeGameDefaults()
        let course = legacyCourse()
        let expected = course.retimed()
        let session = TimeRushSession(course: course, stageIndex: 2)
        var run = MazeRun(level: session.currentLevel)
        run.move(try XCTUnwrap(run.hintDirection))
        let clock = TimedRunState(remainingSeconds: 143.5, hasStarted: true, rewardedExtensions: 3)
        let progress = preservedProgress()
        try saveTimedSnapshot(defaults, session: session, run: run, clock: clock, progress: progress)
        let restored = makeDatedStore(defaults)
        let previousRunID = restored.runID
        let previousReward = try XCTUnwrap(restored.rewardHandler(for: .extraTime))

        restored.replay()

        assertRetimed(restored, from: course)
        XCTAssertEqual(restored.timeRushMazeNumber, 1)
        XCTAssertNotEqual(restored.runID, previousRunID)
        XCTAssertEqual(restored.progress, progress)
        previousReward(.video)
        XCTAssertEqual(restored.clock, TimedRunState(remainingSeconds: expected.timeLimit))

        let relaunched = makeDatedStore(defaults)
        assertRound(relaunched, run: restored.run, session: restored.timeRushSession, clock: restored.clock)
    }

    func testUnstartedLegacyCourseAdoptsAndPersistsTighterBudgetOnRestore() throws {
        let defaults = try makeGameDefaults()
        let course = legacyCourse()
        let progress = preservedProgress()
        try saveTimedSnapshot(defaults, session: TimeRushSession(course: course),
                              run: MazeRun(level: course.levels[0]),
                              clock: TimedRunState(remainingSeconds: course.timeLimit), progress: progress)

        let restored = GameStore(defaults: defaults)

        assertRetimed(restored, from: course)
        XCTAssertEqual(restored.progress, progress)
        let persisted = try savedSnapshot(defaults)
        XCTAssertEqual(persisted.timeRushSession, restored.timeRushSession)
        XCTAssertEqual(persisted.runs["timed"], restored.run)
        XCTAssertEqual(persisted.clocks["timed"], restored.clock)

        let relaunched = makeDatedStore(defaults)
        XCTAssertEqual(relaunched.timeRushSession, restored.timeRushSession)
        XCTAssertEqual(relaunched.clock, restored.clock)
    }

    func testUnstartedLegacyCourseKeepsEarnedExtraTimeWhenItsBudgetChanges() throws {
        let defaults = try makeGameDefaults()
        let course = legacyCourse()
        let expected = course.retimed()
        let clock = TimedRunState(remainingSeconds: course.timeLimit + 60, rewardedExtensions: 2)
        try saveTimedSnapshot(defaults, session: TimeRushSession(course: course),
                              run: MazeRun(level: course.levels[0]), clock: clock)

        let restored = makeDatedStore(defaults)
        let expectedClock = TimedRunState(remainingSeconds: expected.timeLimit + 60, rewardedExtensions: 2)
        XCTAssertEqual(restored.timeRushSession?.course, expected)
        XCTAssertEqual(restored.clock, expectedClock)
        XCTAssertFalse(try XCTUnwrap(restored.clock).hasStarted)
        restored.switchMode(.endless)
        restored.switchMode(.timed)
        XCTAssertEqual(restored.clock, expectedClock, "Restoring the same course must not add or remove rewards again")
        let relaunched = makeDatedStore(defaults)
        XCTAssertEqual(relaunched.clock, expectedClock)
    }

    func testLegacyCourseWaitingInAnotherModeRetimesWhenOpened() throws {
        let defaults = try makeGameDefaults()
        let course = legacyCourse()
        try saveTimedSnapshot(defaults, session: TimeRushSession(course: course),
                              run: MazeRun(level: course.levels[0]),
                              clock: TimedRunState(remainingSeconds: course.timeLimit), mode: .endless)
        let restored = makeDatedStore(defaults)
        XCTAssertFalse(restored.isTimeRush)

        restored.switchMode(.timed)

        assertRetimed(restored, from: course)
    }

    func testUnstartedLegacyCourseRetimesWhenSavedHintRouteWasReplaced() throws {
        let defaults = try makeGameDefaults()
        let course = legacyCourse()
        let initial = MazeRun(level: course.levels[0])
        let saved = try savedRun(initial.level, painted: initial.painted, moves: 0)
        XCTAssertNotEqual(saved, initial, "Cached guidance must not define whether gameplay has started")
        try saveTimedSnapshot(defaults, session: TimeRushSession(course: course), run: saved,
                              clock: TimedRunState(remainingSeconds: course.timeLimit + 60, rewardedExtensions: 2))

        let restored = makeDatedStore(defaults)

        XCTAssertEqual(restored.timeRushSession?.course, course.retimed())
        XCTAssertEqual(restored.run.moves, 0)
        XCTAssertEqual(restored.run.position, initial.position)
        XCTAssertEqual(restored.run.painted, initial.painted)
        XCTAssertEqual(restored.clock, TimedRunState(remainingSeconds: course.retimed().timeLimit + 60,
                                                   rewardedExtensions: 2))
    }

    func testSwitchingModesDailyAndDuelPreservesTimedCourseWithoutChargingAwayTime() throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults, uptime: uptime.now)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let classicRun = store.run
        store.switchMode(.timed)
        try advanceMaze(store)
        store.move(try XCTUnwrap(store.run.hintDirection))
        uptime.tick(store, after: 1.75)
        let timedRun = store.run
        let timedClock = store.clock
        let session = store.timeRushSession

        store.switchMode(.endless)
        XCTAssertEqual(store.run, classicRun)
        XCTAssertFalse(store.isTimeRush)
        uptime.elapsed += 1_000
        let restored = makeDatedStore(defaults, uptime: uptime.now)
        restored.switchMode(.timed)
        assertRound(restored, run: timedRun, session: session, clock: timedClock)
        restored.openDaily()
        restored.move(try XCTUnwrap(restored.run.hintDirection))
        let dailyRun = restored.run
        uptime.elapsed += 1_000
        let dailyRestored = makeDatedStore(defaults, uptime: uptime.now)
        XCTAssertTrue(dailyRestored.isDaily)
        XCTAssertFalse(dailyRestored.isTimeRush)
        XCTAssertEqual(dailyRestored.run, dailyRun)
        dailyRestored.endSpecialSession()
        assertRound(dailyRestored, run: timedRun, session: session, clock: timedClock)
        dailyRestored.openDuel(seed: 11)
        XCTAssertFalse(dailyRestored.isTimeRush)
        uptime.elapsed += 1_000
        dailyRestored.endSpecialSession()
        assertRound(dailyRestored, run: timedRun, session: session, clock: timedClock)
    }

    func testRelaunchBetweenMazesRestoresPendingTransitionInsteadOfRepeatingPrizeOrTimer() throws {
        let defaults = try makeGameDefaults()
        let store = startRound(defaults)
        try completeMaze(store)
        let remaining = store.clock
        let restored = makeDatedStore(defaults)
        XCTAssertTrue(restored.run.isComplete)
        XCTAssertTrue(restored.isAwaitingTimeRushMaze)
        XCTAssertFalse(restored.hasEnded)
        XCTAssertFalse(restored.clockRunning)
        XCTAssertEqual(restored.clock, remaining)
        XCTAssertEqual(restored.progress.points, 0)
        XCTAssertEqual(restored.timeRushMazesCompleted, 1)
        XCTAssertTrue(restored.advanceTimeRushMaze(after: restored.runID))
        XCTAssertEqual(restored.timeRushMazeNumber, 2)
        XCTAssertEqual(restored.clock, remaining)
    }

    func testLegacySnapshotMigratesTimedBoardWithoutLosingOtherProgress() throws {
        let defaults = try makeGameDefaults()
        var progress = preservedProgress()
        let first = MazeLevel.generate(number: 1, mode: .timed)
        progress.completeLevel(first)
        progress.claimAdBonus(level: first)
        progress.points = 987
        progress.directionButtonsEnabled = true
        progress.tutorialDismissed = true
        var classic = MazeRun(level: .generate(number: 8, mode: .endless))
        classic.move(try XCTUnwrap(classic.hintDirection))
        var challenge = MazeRun(level: .generate(number: 5, mode: .challenge))
        challenge.move(try XCTUnwrap(challenge.hintDirection))
        var timed = MazeRun(level: .generate(number: 4, mode: .timed))
        timed.move(try XCTUnwrap(timed.hintDirection))
        let snapshot = GameSnapshot(
            progress: progress, runs: ["endless": classic, "challenge": challenge, "timed": timed],
            clocks: ["timed": TimedRunState(remainingSeconds: 7.25, hasStarted: true, rewardedExtensions: 2)],
            mode: .timed, dailyRun: nil, dailyID: nil, dailyActive: false, themeID: "aurora"
        )
        let payload = try JSONEncoder().encode(snapshot)
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains("\"timeRushSession\""))
        defaults.set(payload, forKey: "prism.snapshot.v2")

        let restored = makeDatedStore(defaults)
        XCTAssertTrue(restored.isTimeRush)
        XCTAssertEqual(restored.run.level.number, 4)
        XCTAssertEqual(restored.timeRushMazeNumber, 1)
        XCTAssertGreaterThanOrEqual(restored.timeRushMazeCount, 5)
        XCTAssertEqual(restored.run.moves, 0)
        XCTAssertFalse(try XCTUnwrap(restored.clock).hasStarted)
        XCTAssertEqual(restored.clock?.rewardedExtensions, 0)
        XCTAssertEqual(restored.progress, progress)
        restored.switchMode(.endless)
        XCTAssertEqual(restored.run, classic)
        restored.switchMode(.challenge)
        XCTAssertEqual(restored.run, challenge)
        restored.switchMode(.timed)
        restored.openLevel(1)
        try completeCourse(restored)
        XCTAssertEqual(restored.earnedPoints, 0, "The redesign must not erase the existing timed completion ledger")
        // A replay adds move records while preserving every legacy ledger,
        // preference, unlock, and wallet field.
        func legacyLedger(_ progress: ProgressData) throws -> NSDictionary {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(progress))
            return try XCTUnwrap(object as? [String: Any]).filter { $0.key != "levelRecords" } as NSDictionary
        }
        XCTAssertEqual(try legacyLedger(restored.progress), try legacyLedger(progress))
    }

    private func assertTimedCadence(number: Int, secondsPerSwipe: TimeInterval, completes: Bool,
                                    file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        uptime.elapsed = 0
        var acceptedMoves = 0
        let defaults = try makeGameDefaults()
        var progress = ProgressData()
        progress.timedLevel = number
        defaults.set(try JSONEncoder().encode(progress), forKey: "prism.progress")
        let store = startRound(defaults)
        store.setPresentationReady(false, for: store.runID)
        let budget = try XCTUnwrap(store.clock?.remainingSeconds, file: file, line: line)
        XCTAssertEqual(store.timeRushMazeCount, 5, file: file, line: line)

        course: for stageIndex in 0..<store.timeRushMazeCount {
            let beforeLoading = store.clock
            uptime.tick(store, after: 20)
            XCTAssertEqual(store.clock, beforeLoading, "Scene loading must not consume play time", file: file, line: line)
            store.setPresentationReady(true, for: store.runID)
            uptime.tick(store, after: 1)
            if stageIndex == 0 {
                XCTAssertEqual(store.clock?.remainingSeconds, budget, file: file, line: line)
                XCTAssertFalse(try XCTUnwrap(store.clock).hasStarted, file: file, line: line)
            }
            if store.isFailed { break }
            for direction in store.run.level.solution {
                if store.run.isComplete { break }
                let previousMoves = store.run.moves
                uptime.elapsed += secondsPerSwipe
                store.move(direction)
                acceptedMoves += store.run.moves - previousMoves
                if store.isFailed { break course }
                XCTAssertEqual(store.run.moves, previousMoves + 1, "The stored route must execute real swipes", file: file, line: line)
            }
            XCTAssertTrue(store.run.isComplete, file: file, line: line)
            if stageIndex < store.timeRushMazeCount - 1 {
                XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID), file: file, line: line)
            }
        }

        XCTAssertEqual(store.clock?.rewardedExtensions, 0, file: file, line: line)
        XCTAssertTrue(store.hasEnded, file: file, line: line)
        if completes {
            XCTAssertFalse(store.isFailed, file: file, line: line)
            XCTAssertEqual(store.timeRushMazesCompleted, 5, file: file, line: line)
            XCTAssertGreaterThan(try XCTUnwrap(store.clock?.remainingSeconds), 0, file: file, line: line)
            XCTAssertEqual(store.progress.completedLevels, 1, file: file, line: line)
            XCTAssertEqual(store.progress.timedLevel, number + 1, file: file, line: line)
        } else {
            XCTAssertTrue(store.isFailed, file: file, line: line)
            XCTAssertLessThan(store.timeRushMazesCompleted, 5, file: file, line: line)
            XCTAssertEqual(store.clock?.remainingSeconds, 0, file: file, line: line)
            XCTAssertEqual(store.progress.completedLevels, 0, file: file, line: line)
            XCTAssertEqual(store.progress.timedLevel, number, file: file, line: line)
        }
        return acceptedMoves
    }

    private func assertRetimed(_ store: GameStore, from course: TimeRushCourse,
                               file: StaticString = #filePath, line: UInt = #line) {
        let expected = course.retimed()
        XCTAssertLessThan(expected.timeLimit, course.timeLimit, file: file, line: line)
        XCTAssertEqual(store.timeRushSession, TimeRushSession(course: expected), file: file, line: line)
        XCTAssertEqual(store.run, MazeRun(level: expected.levels[0]), file: file, line: line)
        XCTAssertEqual(store.clock, TimedRunState(remainingSeconds: expected.timeLimit), file: file, line: line)
        XCTAssertEqual(store.timeRushSession?.course, courseWithLimit(course, expected.timeLimit), file: file, line: line)
    }

    private func legacyCourse() -> TimeRushCourse {
        courseWithLimit(.generate(number: 1), 600)
    }

    private func courseWithLimit(_ course: TimeRushCourse, _ limit: TimeInterval) -> TimeRushCourse {
        let levels = course.levels.map { level in
            MazeLevel(number: level.number, mode: level.mode, width: level.width, height: level.height,
                      openCells: level.openCells, start: level.start, solution: level.solution,
                      moveLimit: level.moveLimit, timeLimit: limit, coinCells: level.coinCells)
        }
        return TimeRushCourse(number: course.number, levels: levels, timeLimit: limit)
    }

    private func preservedProgress() -> ProgressData {
        var progress = ProgressData()
        progress.points = 987
        progress.endlessLevel = 8
        progress.challengeLevel = 5
        progress.timedLevel = 9
        progress.ownedSkinIDs = ["coral", "mint"]
        progress.selectedSkinID = "mint"
        progress.hapticsEnabled = false
        progress.soundEnabled = false
        return progress
    }

    private func saveTimedSnapshot(_ defaults: UserDefaults, session: TimeRushSession, run: MazeRun,
                                   clock: TimedRunState, progress: ProgressData = ProgressData(),
                                   mode: GameMode = .timed) throws {
        let snapshot = GameSnapshot(progress: progress, runs: ["timed": run], clocks: ["timed": clock],
                                    mode: mode, dailyRun: nil, dailyID: nil, dailyActive: false,
                                    themeID: "aurora", timeRushSession: session)
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "prism.snapshot.v2")
    }

    private func advanceMaze(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) throws {
        try completeMaze(store, file: file, line: line)
        XCTAssertFalse(store.hasEnded, file: file, line: line)
        XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID), file: file, line: line)
    }

    private func completeCourse(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) throws {
        let count = store.timeRushMazeCount
        XCTAssertGreaterThan(count, 1, file: file, line: line)
        for _ in 1..<count { try advanceMaze(store, file: file, line: line) }
        try completeMaze(store, file: file, line: line)
        XCTAssertTrue(store.hasEnded, file: file, line: line)
    }
}
#endif
