#if canImport(UIKit)
import XCTest
import Combine
@testable import PrismRoll

@MainActor
final class GameLevelProgressTests: XCTestCase {
    func testOptimalCompletionPersistsAndReplayCannotFarmCoins() async throws {
        let defaults = try makeGameDefaults()
        let store = makeGameStore(defaults)
        try completeMaze(store)
        let moves = store.run.moves
        XCTAssertEqual(store.progress.bestMoves(number: 1, mode: .endless), moves)
        let result = await store.completedRunOptimality(for: store.runID)
        XCTAssertEqual(result, .optimal)
        XCTAssertEqual(store.completedRunOptimalityIfReady(for: store.runID), .optimal)
        XCTAssertTrue(store.progress.hasOptimalCompletion(number: 1, mode: .endless))

        let restored = makeGameStore(defaults)
        XCTAssertTrue(restored.progress.hasOptimalCompletion(number: 1, mode: .endless))
        XCTAssertEqual(restored.progress.bestMoves(number: 1, mode: .endless), moves)
        restored.openLevel(1)
        try completeMaze(restored)
        _ = await restored.completedRunOptimality(for: restored.runID)
        XCTAssertEqual(restored.progress.points, 50)
        XCTAssertEqual(restored.progress.completedLevels, 1)
    }

    func testNonoptimalSolveGetsCheckmarkAndReplayCanEarnCrown() async throws {
        let store = try makeGameStore()
        let first = try XCTUnwrap(store.run.hintDirection)
        let reverse = first.opposite
        store.move(first)
        store.move(reverse)
        store.move(first)
        let hintReady = await store.prepareOptimalHint()
        XCTAssertTrue(hintReady)
        try completeMaze(store)
        let slowerMoves = store.run.moves
        let result = await store.completedRunOptimality(for: store.runID)
        XCTAssertEqual(result, .notOptimal)
        XCTAssertTrue(store.progress.hasCompleted(number: 1, mode: .endless))
        XCTAssertFalse(store.progress.hasOptimalCompletion(number: 1, mode: .endless))
        store.replay()
        try completeMaze(store)
        _ = await store.completedRunOptimality(for: store.runID)
        XCTAssertEqual(store.progress.bestMoves(number: 1, mode: .endless), store.run.moves)
        XCTAssertLessThan(store.run.moves, slowerMoves)
        XCTAssertTrue(store.progress.hasOptimalCompletion(number: 1, mode: .endless))
        XCTAssertEqual(store.progress.points, 50)
    }

    func testSwitchingModesBeforeVerificationFinishesSavesOriginalLevel() async throws {
        let defaults = try makeGameDefaults()
        let store = makeGameStore(defaults)
        let crowned = expectation(description: "Original level crown saved after navigation")
        let observation = store.$progress.first { $0.hasOptimalCompletion(number: 1, mode: .endless) }
            .sink { _ in crowned.fulfill() }
        try completeMaze(store)
        store.switchMode(.challenge)
        await fulfillment(of: [crowned], timeout: 5)
        withExtendedLifetime(observation) {}
        XCTAssertEqual(store.mode, .challenge)
        XCTAssertFalse(store.progress.hasCompleted(number: 1, mode: .challenge))
        XCTAssertNil(store.progress.bestMoves(number: 1, mode: .challenge))
        XCTAssertTrue(makeGameStore(defaults).progress.hasOptimalCompletion(number: 1, mode: .endless))
    }

    func testPendingProofAllowsNextLevelAndSavesItsCrownLater() async throws {
        let defaults = try makeGameDefaults()
        let proof = AsyncStream<MazeOptimality.Result>.makeStream()
        defer { proof.continuation.finish() }
        let store = makeVerifyingStore(defaults) { _ in
            for await result in proof.stream { return result }
            return .undetermined
        }
        store.switchMode(.challenge) // Exercise a mode without bundled minimum counts.
        let crowned = expectation(description: "Delayed proof crowns the original level")
        let observation = store.$progress.first { $0.hasOptimalCompletion(number: 1, mode: .challenge) }
            .sink { _ in crowned.fulfill() }
        try completeMaze(store)
        let completedRunID = store.runID
        XCTAssertNil(store.completedRunOptimalityIfReady(for: completedRunID))
        XCTAssertTrue(store.advanceCompletedLevel(for: completedRunID))
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertFalse(store.progress.hasOptimalCompletion(number: 1, mode: .challenge))

        proof.continuation.yield(.optimal)
        await fulfillment(of: [crowned], timeout: 5)
        withExtendedLifetime(observation) {}
        XCTAssertNil(store.completedRunOptimalityIfReady(for: completedRunID))
        XCTAssertNil(store.completedRunOptimalityIfReady(for: store.runID))
        XCTAssertTrue(makeGameStore(defaults).progress.hasOptimalCompletion(number: 1, mode: .challenge))
    }

    func testPendingProofAllowsNextTimeRushMaze() throws {
        let proof = AsyncStream<MazeOptimality.Result>.makeStream()
        defer { proof.continuation.finish() }
        let store = makeVerifyingStore(try makeGameDefaults()) { _ in
            for await result in proof.stream { return result }
            return .undetermined
        }
        store.switchMode(.timed)
        try completeMaze(store)
        let completedRunID = store.runID
        let remainingSeconds = store.clock?.remainingSeconds
        XCTAssertNil(store.completedRunOptimalityIfReady(for: completedRunID))
        XCTAssertTrue(store.advanceTimeRushMaze(after: completedRunID))
        XCTAssertEqual(store.timeRushMazeNumber, 2)
        XCTAssertEqual(store.clock?.remainingSeconds, remainingSeconds)
        proof.continuation.yield(.optimal)
    }

    func testStoreDeallocationCancelsProofsFromEveryCompletedLevel() async throws {
        let started = expectation(description: "Both completion proofs started")
        started.expectedFulfillmentCount = 2
        let cancelled = expectation(description: "Both owned proofs cancelled")
        cancelled.expectedFulfillmentCount = 2
        weak var releasedStore: GameStore?
        do {
            let store = makeVerifyingStore(try makeGameDefaults()) { _ in
                // Each proof owns its wait; cancelling one must not finish the other.
                let proof = AsyncStream<MazeOptimality.Result>.makeStream()
                defer { proof.continuation.finish() }
                started.fulfill()
                return await withTaskCancellationHandler {
                    for await result in proof.stream { return result }
                    return .undetermined
                } onCancel: {
                    cancelled.fulfill()
                }
            }
            store.switchMode(.challenge)
            try completeMaze(store)
            XCTAssertTrue(store.advanceCompletedLevel(for: store.runID))
            try completeMaze(store)
            await fulfillment(of: [started], timeout: 5)
            releasedStore = store
        }
        XCTAssertNil(releasedStore, "Pending proofs must not retain the game store")
        await fulfillment(of: [cancelled], timeout: 5)
    }

    func testPendingCrownResumesAfterAdvancingAndRestoringStore() async throws {
        let defaults = try makeGameDefaults()
        let started = expectation(description: "Original proof started")
        let proof = AsyncStream<MazeOptimality.Result>.makeStream()
        defer { proof.continuation.finish() }
        let originalMoves: Int
        weak var released: GameStore?
        do {
            let original = makeVerifyingStore(defaults) { _ in
                started.fulfill()
                for await result in proof.stream { return result }
                return .undetermined
            }
            original.switchMode(.challenge)
            try completeMaze(original)
            originalMoves = original.run.moves
            XCTAssertTrue(original.advanceCompletedLevel(for: original.runID))
            await fulfillment(of: [started], timeout: 5)
            XCTAssertEqual(try snapshot(defaults).pendingCompletions?.count, 1)
            released = original
        }
        XCTAssertNil(released)

        let resumed = expectation(description: "Original board proof resumed")
        let restored = makeVerifyingStore(defaults) { run in
            XCTAssertEqual(run.level.number, 1)
            XCTAssertEqual(run.moves, originalMoves)
            resumed.fulfill()
            return .optimal
        }
        let crowned = expectation(description: "Restored proof awarded the original crown")
        let observation = restored.$progress.first { $0.hasOptimalCompletion(number: 1, mode: .challenge) }
            .sink { _ in crowned.fulfill() }
        await fulfillment(of: [resumed, crowned], timeout: 5)
        withExtendedLifetime(observation) {}
        XCTAssertEqual(restored.run.level.number, 2)
        XCTAssertEqual(restored.run.moves, 0)
        XCTAssertNil(restored.completedRunOptimalityIfReady(for: restored.runID))
        XCTAssertNil(try snapshot(defaults).pendingCompletions)
        XCTAssertEqual(restored.progress.points, 50)
    }

    func testRestoredCompletedRunSharesItsPendingProofAndRetriesFailure() async throws {
        let defaults = try makeGameDefaults()
        do {
            let original = makeVerifyingStore(defaults) { _ in .undetermined }
            original.switchMode(.challenge)
            try completeMaze(original)
            let failed = await original.completedRunOptimality(for: original.runID)
            XCTAssertEqual(failed, .undetermined)
            XCTAssertEqual(try snapshot(defaults).pendingCompletions?.count, 1)
        }

        let resumed = expectation(description: "Only one resumed verification runs")
        resumed.assertForOverFulfill = true
        let restored = makeVerifyingStore(defaults) { _ in
            resumed.fulfill()
            return .optimal
        }
        let result = await restored.completedRunOptimality(for: restored.runID)
        await fulfillment(of: [resumed], timeout: 5)
        XCTAssertEqual(result, .optimal)
        XCTAssertEqual(restored.completedRunOptimalityIfReady(for: restored.runID), .optimal)
        XCTAssertTrue(restored.progress.hasOptimalCompletion(number: 1, mode: .challenge))
        XCTAssertNil(try snapshot(defaults).pendingCompletions)
    }

    func testLeavingSpecialSessionCancelsItsUnsavedProof() async throws {
        for daily in [false, true] {
            let defaults = try makeGameDefaults()
            let started = expectation(description: "Special proof started")
            let cancelled = expectation(description: "Special proof cancelled on navigation")
            let proof = AsyncStream<MazeOptimality.Result>.makeStream()
            defer { proof.continuation.finish() }
            let store = makeVerifyingStore(defaults) { _ in
                started.fulfill()
                return await withTaskCancellationHandler {
                    for await result in proof.stream { return result }
                    return .undetermined
                } onCancel: {
                    cancelled.fulfill()
                }
            }
            if daily { store.openDaily() }
            else { store.openDuel(seed: 1, id: "cancel-proof") }
            try completeMaze(store)
            await fulfillment(of: [started], timeout: 5)
            store.endSpecialSession()
            await fulfillment(of: [cancelled], timeout: 5)
            XCTAssertNil(try snapshot(defaults).pendingCompletions)
            XCTAssertFalse(store.progress.hasOptimalCompletion(number: 1, mode: .endless))
        }
    }

    func testSpecialMazesAndSkippedLevelsDoNotEarnCatalogRecords() async throws {
        let store = try makeGameStore()
        store.openDuel(seed: 1, id: "catalog-test")
        try completeMaze(store)
        _ = await store.completedRunOptimality(for: store.runID)
        XCTAssertFalse(store.progress.hasCompleted(number: 1, mode: .endless))
        XCTAssertNil(store.progress.bestMoves(number: 1, mode: .endless))
        store.endSpecialSession()
        store.applyReward(try XCTUnwrap(store.rewardRequest(.skip)))
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertFalse(store.progress.hasCompleted(number: 1, mode: .endless))
        XCTAssertFalse(store.progress.hasOptimalCompletion(number: 1, mode: .endless))
    }

    func testLegacyGridRefreshPreservesWalletLedgerAndOtherMatchingRun() throws {
        let defaults = try makeGameDefaults()
        var progress = ProgressData()
        progress.completeLevel(.generate(number: 1, mode: .endless))
        progress.points = 987
        progress.ownedSkinIDs.append("mint")
        let canonical = MazeLevel.generate(number: 10, mode: .endless)
        let old = MazeLevel(number: 10, mode: .endless, width: 2, height: 1,
                            openCells: [GridCell(row: 0, column: 0), GridCell(row: 0, column: 1)],
                            start: GridCell(row: 0, column: 0), solution: [.right], moveLimit: nil)
        var matching = MazeRun(level: .generate(number: 1, mode: .challenge))
        matching.move(try XCTUnwrap(matching.hintDirection))
        let snapshot = GameSnapshot(progress: progress, runs: ["endless": MazeRun(level: old), "challenge": matching],
                                    clocks: [:], mode: .endless, dailyRun: nil, dailyID: nil,
                                    dailyActive: false, themeID: "aurora")
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "prism.snapshot.v2")
        let store = GameStore(defaults: defaults)
        XCTAssertEqual(store.run, MazeRun(level: canonical))
        XCTAssertEqual(store.progress, progress)
        store.switchMode(.challenge)
        XCTAssertEqual(store.run, matching)
        store.switchMode(.endless)
        XCTAssertEqual(store.run.level, canonical)
        XCTAssertEqual(GameStore(defaults: defaults).run.level, canonical)
    }

    func testLegacyTimeRushGridRefreshesWholeCourseAndRetainsEarnedTime() throws {
        let defaults = try makeGameDefaults()
        let course = TimeRushCourse.generate(number: 1)
        let wrong = MazeLevel(number: 1, mode: .timed, width: 2, height: 1,
                             openCells: [GridCell(row: 0, column: 0), GridCell(row: 0, column: 1)],
                             start: GridCell(row: 0, column: 0), solution: [.right], moveLimit: nil)
        var levels = course.levels
        levels[2] = wrong
        let session = TimeRushSession(course: TimeRushCourse(number: 1, levels: levels, timeLimit: course.timeLimit), stageIndex: 2)
        let snapshot = GameSnapshot(progress: ProgressData(), runs: ["timed": MazeRun(level: wrong)],
                                    clocks: ["timed": TimedRunState(remainingSeconds: 10, hasStarted: true, rewardedExtensions: 2)],
                                    mode: .timed, dailyRun: nil, dailyID: nil, dailyActive: false,
                                    themeID: "aurora", timeRushSession: session)
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "prism.snapshot.v2")
        let store = GameStore(defaults: defaults)
        XCTAssertEqual(store.timeRushSession, TimeRushSession(course: course))
        XCTAssertEqual(store.run, MazeRun(level: course.levels[0]))
        XCTAssertEqual(store.clock?.remainingSeconds, course.timeLimit + 60)
        XCTAssertEqual(store.clock?.rewardedExtensions, 2)
        XCTAssertEqual(store.clock?.hasStarted, false)
    }

    func testLegacyLimitedMovesRefreshKeepsEarnedExtraMoves() throws {
        let defaults = try makeGameDefaults()
        let wrong = MazeLevel(number: 1, mode: .challenge, width: 2, height: 1,
                             openCells: [GridCell(row: 0, column: 0), GridCell(row: 0, column: 1)],
                             start: GridCell(row: 0, column: 0), solution: [.right], moveLimit: 3)
        var saved = MazeRun(level: wrong)
        saved.grantExtraMoves(count: 6)
        let snapshot = GameSnapshot(progress: ProgressData(), runs: ["challenge": saved], clocks: [:],
                                    mode: .challenge, dailyRun: nil, dailyID: nil, dailyActive: false, themeID: "aurora")
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "prism.snapshot.v2")
        let store = GameStore(defaults: defaults)
        XCTAssertEqual(store.run.level, .generate(number: 1, mode: .challenge))
        XCTAssertEqual(store.run.extraMovesGranted, 6)
    }

    private func makeVerifyingStore(_ defaults: UserDefaults, verifier: @escaping @Sendable (MazeRun) async -> MazeOptimality.Result) -> GameStore {
        let store = GameStore(defaults: defaults, uptime: { 0 }, completionVerifier: verifier)
        store.setHaptics(false)
        store.setSound(false)
        return store
    }

    private func snapshot(_ defaults: UserDefaults) throws -> GameSnapshot {
        try JSONDecoder().decode(GameSnapshot.self, from: XCTUnwrap(defaults.data(forKey: "prism.snapshot.v2")))
    }
}
#endif
