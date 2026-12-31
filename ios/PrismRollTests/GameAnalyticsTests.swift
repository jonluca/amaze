#if canImport(UIKit)
import XCTest
@testable import PrismRoll

@MainActor
final class GameAnalyticsTests: XCTestCase {
    private lazy var recorder = RecordingGameAnalytics()

    func testAcceptedPlayStartsAndCompletesOnceWithoutBlockedOrStaleInputEvents() throws {
        let defaults = try makeGameDefaults()
        let store = makeStore(defaults)
        XCTAssertTrue(recorder.recorded.isEmpty)
        store.move(try blockedDirection(in: store))
        store.move(try XCTUnwrap(store.run.hintDirection), for: UUID())
        XCTAssertTrue(recorder.recorded.isEmpty)

        playSolution(store)
        store.move(.up)
        XCTAssertTrue(store.run.isComplete)
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_end").count, 1)
        XCTAssertEqual(recorder.events("level_end").first?.parameters["success"] as? Int, 1)
        XCTAssertEqual(recorder.events("level_end").first?.parameters["moves"] as? Int, store.run.moves)
        XCTAssertEqual(recorder.events("earn_virtual_currency").count, 1)

        let restored = makeStore(defaults)
        restored.tick()
        XCTAssertEqual(recorder.events("level_end").count, 1, "Loading completed boards and proof recovery must not fabricate wins")
    }

    func testModeAndRelaunchResumeDoNotCreateNewLevelStarts() throws {
        let defaults = try makeGameDefaults()
        let store = makeStore(defaults)
        let solution = store.run.level.solution
        XCTAssertGreaterThan(solution.count, 2)
        store.move(solution[0])
        store.switchMode(.challenge)
        store.switchMode(.endless)
        store.move(solution[1])
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_resumed").count, 1)
        XCTAssertEqual(recorder.events("mode_selected").count, 2)

        let restored = makeStore(defaults)
        restored.move(solution[2])
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_resumed").count, 2)
    }

    func testDailyOpeningPlayingResumingAndRolloverKeepStartsAccurate() throws {
        let defaults = try makeGameDefaults()
        let calendar = Calendar.current
        var date = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_788_696_000)).addingTimeInterval(43_200)
        let store = makeStore(defaults, now: { date })
        store.openDaily()
        XCTAssertEqual(recorder.events("daily_opened").count, 1)
        XCTAssertTrue(recorder.events("level_start").isEmpty, "Opening the daily is navigation, not accepted play")
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_start").first?.parameters["play_context"] as? String, "daily")

        store.endSpecialSession()
        store.openDaily()
        XCTAssertEqual(recorder.events("daily_opened").last?.parameters["resumed"] as? Int, 1)
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertEqual(recorder.events("level_resumed").count, 1)
        XCTAssertEqual(recorder.events("level_start").count, 1)
        let restored = makeStore(defaults, now: { date })
        restored.move(try XCTUnwrap(restored.run.hintDirection))
        XCTAssertEqual(recorder.events("level_resumed").count, 2)
        XCTAssertEqual(recorder.events("level_resumed").last?.parameters["play_context"] as? String, "daily")

        date = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: date))
        restored.move(.up)
        XCTAssertFalse(restored.isDaily, "A rollover retires the previous daily before accepting its stale input")
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_resumed").count, 2)
        restored.openDaily()
        XCTAssertEqual(recorder.events("daily_opened").count, 3)
        XCTAssertEqual(recorder.events("daily_opened").last?.parameters["resumed"] as? Int, 0)
        XCTAssertEqual(recorder.events("level_start").count, 1)
        restored.move(try XCTUnwrap(restored.run.hintDirection))
        XCTAssertEqual(recorder.events("level_start").count, 2)
        XCTAssertTrue(recorder.events("level_start").allSatisfy { $0.parameters["play_context"] as? String == "daily" })
    }

    func testMazePickupCurrencyMatchesWalletAndCannotBeEarnedAgainOnReplay() throws {
        let defaults = try makeGameDefaults()
        var progress = ProgressData()
        progress.endlessLevel = 5
        defaults.set(try JSONEncoder().encode(progress), forKey: "prism.progress")
        let store = makeStore(defaults)
        let level = store.run.level
        XCTAssertFalse(level.coinCells.isEmpty)
        for direction in level.solution {
            store.move(direction)
            let reportedCoins = recorder.events("earn_virtual_currency").reduce(0) {
                $0 + ($1.parameters["value"] as? Int ?? 0)
            }
            XCTAssertEqual(reportedCoins, store.progress.points, "Every persisted pickup and completion credit must be represented")
        }
        let pickups = recorder.events("earn_virtual_currency").filter { $0.parameters["source"] as? String == "maze_pickup" }
        XCTAssertFalse(pickups.isEmpty)
        XCTAssertLessThanOrEqual(pickups.count, MazeLevel.maximumCoinCount)
        XCTAssertEqual(pickups.reduce(0) { $0 + ($1.parameters["value"] as? Int ?? 0) }, level.coinCells.count * MazeLevel.coinValue)
        let earnedEventCount = recorder.events("earn_virtual_currency").count
        let earnedBalance = store.progress.points
        func checkReplay(_ game: GameStore, file: StaticString = #filePath, line: UInt = #line) {
            game.replay()
            for direction in level.solution { game.move(direction) }
            XCTAssertTrue(game.run.isComplete, file: file, line: line)
            XCTAssertEqual(game.progress.points, earnedBalance, file: file, line: line)
            XCTAssertEqual(recorder.events("earn_virtual_currency").count, earnedEventCount, file: file, line: line)
        }
        checkReplay(store)
        checkReplay(makeStore(defaults))
    }

    func testTimeRushSeparatesFiveMazeCompletionsFromOneRoundWin() throws {
        let store = makeStore(try makeGameDefaults())
        store.switchMode(.timed)
        for stage in 1...store.timeRushMazeCount {
            playSolution(store)
            XCTAssertEqual(recorder.events("time_rush_maze_completed").count, stage)
            if stage < store.timeRushMazeCount {
                XCTAssertTrue(recorder.events("level_end").isEmpty)
                XCTAssertTrue(recorder.events("earn_virtual_currency").isEmpty)
                let completedID = store.runID
                XCTAssertTrue(store.advanceTimeRushMaze(after: completedID))
                XCTAssertFalse(store.advanceTimeRushMaze(after: completedID))
            }
        }
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("time_rush_maze_started").count, 5)
        XCTAssertEqual(recorder.events("level_end").count, 1)
        XCTAssertEqual(recorder.events("level_end").first?.parameters["stage_index"] as? Int, 5)
        XCTAssertEqual(recorder.events("earn_virtual_currency").count, 1)
    }

    func testTimerFailureCanReviveAndWinWithoutRepeatedFailuresOrRewards() throws {
        let clock = GameClock()
        let store = makeStore(try makeGameDefaults(), uptime: clock.now)
        store.switchMode(.timed)
        let firstSolution = store.run.level.solution
        store.move(try XCTUnwrap(firstSolution.first))
        clock.tick(store, after: 1_000)
        store.tick()
        XCTAssertEqual(recorder.events("level_failed").count, 1)
        XCTAssertEqual(recorder.events("level_failed").first?.parameters["reason"] as? String, "time_expired")
        XCTAssertTrue(recorder.events("level_end").isEmpty)

        let reward = try XCTUnwrap(store.rewardHandler(for: .extraTime))
        store.beginReward()
        reward(.video)
        reward(.video)
        store.finishReward()
        XCTAssertEqual(recorder.events("level_revived").count, 1)
        XCTAssertEqual(recorder.events("gameplay_reward_earned").count, 1)
        for direction in firstSolution.dropFirst() { store.move(direction) }
        for _ in 1..<store.timeRushMazeCount {
            XCTAssertTrue(store.isAwaitingTimeRushMaze)
            XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID))
            playSolution(store)
        }
        XCTAssertTrue(store.run.isComplete)
        XCTAssertEqual(recorder.events("level_start").count, 1)
        XCTAssertEqual(recorder.events("level_end").count, 1)
    }

    func testPausedTimeCannotProduceFailuresAndRestartAndSkipAreDistinct() throws {
        let clock = GameClock()
        let store = makeStore(try makeGameDefaults(), uptime: clock.now)
        store.switchMode(.timed)
        store.move(try XCTUnwrap(store.run.hintDirection))
        for pause in [GamePause.inactive, .hidden, .modal] {
            pause.set(true, on: store)
            clock.elapsed += 1_000
            pause.set(false, on: store)
        }
        XCTAssertTrue(recorder.events("level_failed").isEmpty)
        store.replay()
        XCTAssertEqual(recorder.events("level_restarted").count, 1)
        let skip = try XCTUnwrap(store.rewardHandler(for: .skip))
        skip(.video)
        skip(.video)
        XCTAssertEqual(recorder.events("level_skipped").count, 1)
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertTrue(recorder.events("level_end").isEmpty)
    }

    func testMoveLimitFailureAndRevivalRecordOnlyActualTransitions() throws {
        let store = makeStore(try makeGameDefaults())
        store.switchMode(.challenge)
        let forward = try exhaustMoves(store)
        store.move(forward)
        store.tick()
        XCTAssertEqual(recorder.events("level_failed").count, 1)
        XCTAssertEqual(recorder.events("level_failed").first?.parameters["reason"] as? String, "move_limit")
        let reward = try XCTUnwrap(store.rewardHandler(for: .extraMoves))
        reward(.video)
        reward(.video)
        XCTAssertFalse(store.isFailed)
        XCTAssertEqual(recorder.events("level_revived").count, 1)
        XCTAssertEqual(recorder.events("gameplay_reward_earned").count, 1)
        XCTAssertTrue(recorder.events("level_end").isEmpty)
    }

    func testCurrencyAndCollectionEventsFollowActualIdempotentCreditsAndSpending() throws {
        let defaults = try makeGameDefaults()
        let directory = FileManager.default.temporaryDirectory.appending(path: "GameAnalytics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore(defaults, progressFileURL: directory.appending(path: "progress.json"))
        store.claimDaily()
        store.claimDaily()
        XCTAssertEqual(recorder.events("earn_virtual_currency").count, 1)
        let request = try XCTUnwrap(store.beginCoinReward())
        XCTAssertEqual(store.claimCoinReward(request), GameStore.videoCoinReward)
        XCTAssertEqual(store.claimCoinReward(request), 0)
        store.finishReward()
        XCTAssertEqual(recorder.events("earn_virtual_currency").count, 2)

        let pack = try XCTUnwrap(CoinPack.catalog.first)
        let purchase = CoinPurchase(transactionID: "not-for-analytics", productID: pack.id, quantity: 1)
        _ = try store.deliverCoinPurchase(purchase)
        _ = try store.deliverCoinPurchase(purchase)
        XCTAssertEqual(recorder.events("earn_virtual_currency").count, 3)
        let skin = try XCTUnwrap(BallSkin.catalog.first { $0.id == "mint" })
        store.selectSkin(skin)
        store.selectSkin(skin)
        XCTAssertEqual(recorder.events("spend_virtual_currency").count, 1)
        XCTAssertEqual(recorder.events("spend_virtual_currency").first?.parameters["value"] as? Int, skin.price)
        XCTAssertEqual(recorder.events("skin_unlocked").count, 1)
        XCTAssertEqual(recorder.events("skin_equipped").count, 1)
        XCTAssertFalse(recorder.recorded.contains { $0.parameters.values.contains { String(describing: $0).contains("not-for-analytics") } })
    }

    private func makeStore(_ defaults: UserDefaults,
                           uptime: @escaping () -> TimeInterval = { 0 }, progressFileURL: URL? = nil,
                           now: @escaping () -> Date = Date.init) -> GameStore {
        let store = GameStore(defaults: defaults, progressFileURL: progressFileURL, now: now, uptime: uptime,
                              completionVerifier: { _ in .undetermined },
                              optimalHintSolver: { _, _, _ in nil }, analytics: recorder)
        store.setHaptics(false)
        store.setSound(false)
        return store
    }
}
#endif
