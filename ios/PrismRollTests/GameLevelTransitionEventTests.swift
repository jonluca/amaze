#if canImport(UIKit)
import Combine
import XCTest
@testable import PrismRoll

@MainActor
final class GameLevelTransitionEventTests: XCTestCase {
    func testAutomaticSoloAdvancePublishesCompletedBoardBeforeReplacingItOnce() throws {
        let store = try makeGameStore()
        for mode in [GameMode.endless, .challenge] {
            store.switchMode(mode)
            assertTransition(store, advance: store.advanceCompletedLevel) {
                XCTAssertFalse(store.run.isComplete)
            }
        }
    }

    func testTimeRushEntryPublishesPreviousStageAndClockBeforeMutation() throws {
        let store = try makeGameStore()
        store.switchMode(.timed)
        XCTAssertEqual(store.timeRushMazeNumber, 1)
        assertTransition(store, advance: store.advanceTimeRushMaze) {
            XCTAssertEqual(store.timeRushMazeNumber, 2)
            XCTAssertFalse(store.advanceTimeRushMaze(after: store.runID))
        }
    }

    func testDailyAdvancePublishesDailyBoardBeforeRestoringSoloRun() throws {
        let store = try makeGameStore()
        let soloRun = store.run
        store.openDaily()
        XCTAssertTrue(store.isDaily)
        assertTransition(store, advance: store.advanceCompletedLevel) {
            XCTAssertFalse(store.isDaily)
            XCTAssertEqual(store.run, soloRun)
        }
    }

    private func assertTransition(_ store: GameStore, advance: (UUID) -> Bool,
                                  file: StaticString = #filePath, line: UInt = #line, after: () -> Void) {
        let daily = store.isDaily
        let stage = store.timeRushMazeNumber
        playSolution(store, file: file, line: line)
        let id = store.runID
        var events: [UUID] = []
        let subscription = store.levelTransitionEvents.sink {
            [run = store.run, session = store.timeRushSession, clock = store.clock] event in
            events.append(event)
            XCTAssertEqual(event, id, file: file, line: line)
            XCTAssertEqual(store.runID, id, file: file, line: line)
            XCTAssertEqual(store.run, run, file: file, line: line)
            XCTAssertTrue(store.run.isComplete, file: file, line: line)
            XCTAssertEqual(store.isDaily, daily, file: file, line: line)
            XCTAssertEqual(store.timeRushSession, session, file: file, line: line)
            XCTAssertEqual(store.timeRushMazeNumber, stage, file: file, line: line)
            XCTAssertEqual(store.clock, clock, file: file, line: line)
        }
        defer { subscription.cancel() }

        XCTAssertTrue(advance(id), file: file, line: line)
        XCTAssertEqual(events, [id], file: file, line: line)
        XCTAssertNotEqual(store.runID, id, file: file, line: line)
        after()
        XCTAssertFalse(advance(id), file: file, line: line)
        XCTAssertEqual(events, [id], file: file, line: line)
    }

    func testManualNavigationAndInvalidCallbacksDoNotRequestEntryAnimation() throws {
        let store = try makeGameStore()
        let subscription = store.levelTransitionEvents.sink { XCTFail("Unexpected level transition for \($0)") }
        defer { subscription.cancel() }

        XCTAssertFalse(store.advanceCompletedLevel(for: store.runID))
        XCTAssertFalse(store.advanceTimeRushMaze(after: store.runID))
        playSolution(store)
        let staleID = store.runID
        store.replay()
        XCTAssertFalse(store.advanceCompletedLevel(for: staleID))
        store.switchMode(.challenge)
        store.openLevel(1)
        store.nextLevel()
        store.openDaily()
        store.endSpecialSession()
    }

    func testCompletedDuelDoesNotPublishSoloTransition() throws {
        let store = try makeGameStore()
        store.openDuel(seed: 1)
        playSolution(store)
        let subscription = store.levelTransitionEvents.sink { XCTFail("Unexpected level transition for \($0)") }
        defer { subscription.cancel() }

        XCTAssertFalse(store.advanceCompletedLevel(for: store.runID))
        XCTAssertFalse(store.advanceTimeRushMaze(after: store.runID))
    }
}
#endif
