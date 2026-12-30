#if canImport(UIKit)
import Combine
import XCTest
@testable import PrismRoll

@MainActor
final class GameLifecycleTests: XCTestCase {
    func testTimerStartsOnFirstValidMoveAndUsesElapsedTime() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 100.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        let initial = try XCTUnwrap(store.clock?.remainingSeconds)
        elapsed += 100
        store.tick()
        XCTAssertEqual(store.clock?.remainingSeconds, initial)
        XCTAssertFalse(store.clockRunning)
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertTrue(store.clockRunning)
        elapsed += 2.5
        store.tick()
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), initial - 2.5, accuracy: 0.001)
    }

    func testTimerOnlyRedrawsWhenTheDisplayedSecondChanges() throws {
        var elapsed = 0.0
        let store = makeGameStore(try makeGameDefaults(), uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let initial = try XCTUnwrap(store.clock?.remainingSeconds)
        var changes = 0
        let subscription = store.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        for tick in 1...9 {
            elapsed = Double(tick) / 10
            store.tick()
        }
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), initial - 0.9, accuracy: 0.001)
        elapsed = 1.1
        store.tick()
        XCTAssertEqual(changes, 1)
    }

    func testBackgroundHiddenAndModalTimeDoNotConsumeCountdown() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let initial = try XCTUnwrap(store.clock?.remainingSeconds)
        elapsed += 1
        store.setActivity(active: false)
        elapsed += 100
        store.setActivity(active: true)
        elapsed += 1
        store.setActivity(visible: false)
        elapsed += 100
        store.setActivity(visible: true)
        elapsed += 1
        store.setActivity(modal: true)
        elapsed += 100
        store.setActivity(modal: false)
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), initial - 3, accuracy: 0.001)
        elapsed += 2
        store.tick()
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), initial - 5, accuracy: 0.001)
    }

    func testRewardPresentationPausesTimerAndBlocksMovesUntilDismissal() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let before = store.run
        let initial = try XCTUnwrap(store.clock?.remainingSeconds)
        store.beginReward()
        elapsed += 120
        store.tick()
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertEqual(store.run, before)
        XCTAssertEqual(store.clock?.remainingSeconds, initial)
        store.finishReward() // An early close grants nothing.
        XCTAssertNil(store.hint)
        elapsed += 1
        store.tick()
        XCTAssertEqual(try XCTUnwrap(store.clock?.remainingSeconds), initial - 1, accuracy: 0.001)
    }

    func testEarnedTimeRewardRevivesExpiredRunOnlyOnce() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        elapsed += 1_000
        store.tick()
        XCTAssertTrue(store.isFailed)
        let request = try XCTUnwrap(store.rewardRequest(.extraTime))
        store.beginReward()
        elapsed += 100
        store.applyReward(request)
        store.applyReward(request)
        XCTAssertEqual(store.clock?.remainingSeconds, 30)
        XCTAssertEqual(store.clock?.rewardedExtensions, 1)
        XCTAssertFalse(store.isFailed)
        XCTAssertFalse(store.clockRunning, "An earned callback must not resume the clock while the ad is still open")
        store.finishReward()
        elapsed += 1
        store.tick()
        XCTAssertEqual(store.clock?.remainingSeconds, 29)
    }

    func testExpiredCountdownCannotOfferHintBeforeNextUITick() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        elapsed += 1_000
        XCTAssertNil(store.rewardRequest(.hint), "Ad eligibility must refresh elapsed time before promising a usable hint")
        XCTAssertTrue(store.isFailed)
        XCTAssertNotNil(store.rewardRequest(.extraTime))
    }

    func testStaleRewardCannotAffectReplayedOrDifferentModeRun() throws {
        let defaults = try makeGameDefaults()
        let store = makeGameStore(defaults)
        store.switchMode(.timed)
        let request = try XCTUnwrap(store.rewardRequest(.extraTime))
        store.replay()
        let resetClock = store.clock
        store.applyReward(request)
        XCTAssertEqual(store.clock, resetClock)
        let otherRequest = try XCTUnwrap(store.rewardRequest(.skip))
        store.switchMode(.challenge)
        let challenge = store.run
        store.applyReward(otherRequest)
        XCTAssertEqual(store.run, challenge)
        XCTAssertEqual(store.progress.challengeLevel, 1)
        XCTAssertEqual(store.progress.timedLevel, 1)
    }

    func testHintRequiresMatchingPositionAndRewardCallback() async throws {
        let store = try makeGameStore()
        let ready = await store.prepareOptimalHint()
        XCTAssertTrue(ready)
        let stale = try XCTUnwrap(store.rewardRequest(.hint))
        store.move(try XCTUnwrap(store.run.hintDirection))
        store.applyReward(stale)
        XCTAssertNil(store.hint)
        let nextReady = await store.prepareOptimalHint()
        XCTAssertTrue(nextReady)
        let request = try XCTUnwrap(store.rewardRequest(.hint))
        store.beginReward()
        XCTAssertNil(store.hint)
        store.applyReward(request)
        XCTAssertEqual(store.hint, store.run.hintDirection)
        XCTAssertNotNil(store.hint)
        store.finishReward()
    }

    func testMoveRewardAndSkipAreIdempotentAndSkipDoesNotEarnCoins() throws {
        let store = try makeGameStore()
        store.switchMode(.challenge)
        let initialMoves = try XCTUnwrap(store.run.remainingMoves)
        let moves = try XCTUnwrap(store.rewardRequest(.extraMoves))
        store.applyReward(moves)
        store.applyReward(moves)
        XCTAssertEqual(store.run.remainingMoves, initialMoves + 3)
        let skip = try XCTUnwrap(store.rewardRequest(.skip))
        store.applyReward(skip)
        store.applyReward(skip)
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertEqual(store.progress.challengeLevel, 2)
        XCTAssertEqual(store.progress.points, 0)
        XCTAssertEqual(store.progress.completedLevels, 0)
    }

    func testExpiryPersistsEvenWhenLessThanOneSecondWasLeft() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        elapsed = try XCTUnwrap(store.clock).remainingSeconds - 0.25
        store.tick()
        XCTAssertFalse(store.isFailed)
        elapsed += 0.25
        store.tick()
        XCTAssertTrue(store.isFailed)
        XCTAssertTrue(GameStore(defaults: defaults, uptime: { elapsed }).isFailed)
    }

    func testTimerRelaunchRestoresRemainingTimeWithoutChargingOfflineDuration() throws {
        let defaults = try makeGameDefaults()
        var elapsed = 0.0
        let store = makeGameStore(defaults, uptime: { elapsed })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        elapsed += 3.25
        store.setActivity(active: false)
        let remaining = try XCTUnwrap(store.clock?.remainingSeconds)
        elapsed += 10_000
        let restored = GameStore(defaults: defaults, uptime: { elapsed })
        restored.tick()
        XCTAssertEqual(restored.run, store.run)
        XCTAssertEqual(restored.clock?.remainingSeconds, remaining)
        XCTAssertEqual(restored.mode, .timed)
        elapsed += 1
        restored.tick()
        XCTAssertEqual(try XCTUnwrap(restored.clock?.remainingSeconds), remaining - 1, accuracy: 0.001)
    }

    func testDailyClaimIsOncePerDayAcrossRelaunchAndStreakResetsAfterMiss() throws {
        let defaults = try makeGameDefaults()
        var date = Date(timeIntervalSince1970: 1_788_696_000)
        let store = makeGameStore(defaults, now: { date })
        store.claimDaily()
        let first = store.progress.points
        store.claimDaily()
        XCTAssertEqual(store.progress.points, first)
        let restored = GameStore(defaults: defaults, now: { date })
        XCTAssertEqual(restored.dailyReward, 0)
        XCTAssertEqual(restored.currentStreak, 1)
        date = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        restored.claimDaily()
        XCTAssertEqual(restored.currentStreak, 2)
        XCTAssertGreaterThan(restored.progress.points, first)
        date = Calendar.current.date(byAdding: .day, value: 2, to: date)!
        restored.claimDaily()
        XCTAssertEqual(restored.currentStreak, 1)
    }

    func testDuelCannotGrantRewardsOrOverwriteSoloRun() throws {
        let defaults = try makeGameDefaults()
        let store = makeGameStore(defaults)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let solo = store.run
        store.openDuel(seed: 1, id: "test-duel")
        XCTAssertNil(store.rewardRequest(.hint))
        XCTAssertNil(store.rewardRequest(.skip))
        for direction in store.run.level.solution { store.move(direction) }
        XCTAssertTrue(store.run.isComplete)
        XCTAssertEqual(store.progress.points, 0)
        XCTAssertEqual(store.progress.completedLevels, 0)
        store.endSpecialSession()
        XCTAssertEqual(store.run, solo)
        XCTAssertEqual(GameStore(defaults: defaults).run, solo)
    }

    func testMidnightTickRefreshesDailyClaimWithoutNavigation() throws {
        let defaults = try makeGameDefaults()
        let calendar = Calendar.current
        let midnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1,
            to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_788_696_000))))
        var date = midnight.addingTimeInterval(-1)
        let store = makeGameStore(defaults, now: { date }, uptime: { 0 })
        store.claimDaily()
        let oldDay = store.dailyChallenge.id
        let solo = store.run
        let balance = store.progress.points
        XCTAssertEqual(store.dailyReward, 0)

        date = midnight.addingTimeInterval(1)
        store.tick()
        XCTAssertNotEqual(store.dailyChallenge.id, oldDay)
        XCTAssertGreaterThan(store.dailyReward, 0)
        XCTAssertEqual(store.run, solo, "Refreshing the calendar must not replace an ordinary solo run")
        XCTAssertEqual(store.progress.points, balance)
        store.claimDaily()
        XCTAssertEqual(store.currentStreak, 2)
        XCTAssertEqual(store.progress.points, balance + 30)
        store.tick()
        store.claimDaily()
        XCTAssertEqual(store.progress.points, balance + 30)
    }

    func testMidnightSwipeRetiresDailyWithoutMovingRestoredSoloRun() throws {
        let defaults = try makeGameDefaults()
        let calendar = Calendar.current
        let midnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1,
            to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_788_696_000))))
        var date = midnight.addingTimeInterval(-1)
        let store = makeGameStore(defaults, now: { date }, uptime: { 0 })
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        let solo = store.run
        let soloClock = store.clock
        let legalSoloDirection = try XCTUnwrap(solo.hintDirection)
        store.openDaily()
        let expiredRunID = store.runID
        let expiredDaily = store.dailyChallenge
        let staleReward = try XCTUnwrap(store.rewardRequest(.extraMoves))

        date = midnight.addingTimeInterval(1)
        store.move(legalSoloDirection)
        XCTAssertFalse(store.isDaily)
        XCTAssertNotEqual(store.runID, expiredRunID)
        XCTAssertNotEqual(store.dailyChallenge.id, expiredDaily.id)
        XCTAssertEqual(store.run, solo, "A swipe intended for the retired daily must not move the restored maze")
        XCTAssertEqual(store.clock, soloClock)
        XCTAssertNotNil(store.notice)
        XCTAssertEqual(store.progress.points, 0)
        XCTAssertFalse(store.progress.hasCompletedDailyChallenge(expiredDaily))
        store.applyReward(staleReward)
        XCTAssertEqual(store.run, solo)

        store.tick() // Calendar refresh -> special-session exit -> save must not recurse.
        XCTAssertEqual(store.run, solo)
        let restored = GameStore(defaults: defaults, now: { date }, uptime: { 0 })
        XCTAssertFalse(restored.isDaily)
        XCTAssertEqual(restored.run, solo)
        XCTAssertEqual(restored.dailyChallenge.id, store.dailyChallenge.id)
    }

    func testMidnightRewardRequestCannotTargetReplacementSoloMaze() throws {
        let defaults = try makeGameDefaults()
        let calendar = Calendar.current
        let midnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1,
            to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_788_696_000))))
        var date = midnight.addingTimeInterval(-1)
        let store = makeGameStore(defaults, now: { date }, uptime: { 0 })
        let solo = store.run
        store.openDaily()
        date = midnight.addingTimeInterval(1)

        XCTAssertNil(store.rewardRequest(.hint), "The daily hint button must not start an ad for a different replacement maze")
        XCTAssertFalse(store.isDaily)
        XCTAssertEqual(store.run, solo)
        XCTAssertNil(store.hint)
        XCTAssertNotNil(store.notice)
    }

    func testVersionOneProgressAndPartialRunMigrateWithoutDataLoss() throws {
        let defaults = try makeGameDefaults()
        let oldProgress = Data("""
        {"points":450,"endlessLevel":8,"challengeLevel":3,"ownedSkinIDs":["coral","mint"],"selectedSkinID":"mint","hapticsEnabled":false,"soundEnabled":false,"completedLevels":9,"rewardedLevelKeys":["endless:1"],"bonusLevelKeys":["endless:1"]}
        """.utf8)
        var oldRun = MazeRun(level: .generate(number: 8, mode: .endless))
        _ = oldRun.move(try XCTUnwrap(oldRun.hintDirection))
        var runJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(oldRun)) as? [String: Any])
        runJSON.removeValue(forKey: "extraMovesGranted")
        var levelJSON = try XCTUnwrap(runJSON["level"] as? [String: Any])
        levelJSON.removeValue(forKey: "timeLimit")
        levelJSON.removeValue(forKey: "coinCells")
        runJSON["level"] = levelJSON
        defaults.set(oldProgress, forKey: "prism.progress")
        defaults.set(try JSONSerialization.data(withJSONObject: ["endless": runJSON]), forKey: "prism.runs")
        defaults.set("endless", forKey: "prism.mode")
        let store = GameStore(defaults: defaults)
        XCTAssertEqual(store.progress.points, 450)
        XCTAssertEqual(store.progress.completedLevels, 9)
        XCTAssertEqual(store.progress.endlessLevel, 8)
        XCTAssertEqual(store.progress.timedLevel, 1)
        XCTAssertEqual(store.skin.id, "mint")
        XCTAssertEqual(store.run.position, oldRun.position)
        XCTAssertEqual(store.run.painted, oldRun.painted)
        XCTAssertEqual(store.run.extraMovesGranted, 0)
        XCTAssertFalse(store.progress.soundEnabled)
        XCTAssertNotNil(defaults.data(forKey: "prism.snapshot.v2"), "Migration should persist without a settings change")
        let restored = GameStore(defaults: defaults)
        XCTAssertEqual(restored.progress, store.progress)
        XCTAssertEqual(restored.run, store.run)
    }
}
#endif
