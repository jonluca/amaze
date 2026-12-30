#if canImport(UIKit)
import Combine
import XCTest
@testable import PrismRoll

@MainActor
final class GameCoachingTests: XCTestCase {
    func testIntroductoryHintsAreLimitedToUnfinishedEarlyClassicMazes() throws {
        let store = try makeDatedStore()
        XCTAssertTrue(store.offersIntroductoryHints)
        XCTAssertTrue(store.showsTutorial)
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertFalse(store.hasEnded)
        XCTAssertTrue(store.offersIntroductoryHints, "A first move must not remove the introductory hint allowance")

        for mode in [GameMode.timed, .challenge] {
            store.switchMode(mode)
            XCTAssertFalse(store.offersIntroductoryHints)
            XCTAssertFalse(store.showsTutorial)
        }
        store.switchMode(.endless)
        XCTAssertTrue(store.offersIntroductoryHints)
        store.openDaily()
        XCTAssertFalse(store.offersIntroductoryHints)
        XCTAssertFalse(store.showsTutorial)
        store.endSpecialSession()
        XCTAssertTrue(store.offersIntroductoryHints)
        store.openDuel(seed: 1, id: "coaching-scope")
        XCTAssertEqual(store.run.level.number, 1)
        XCTAssertFalse(store.offersIntroductoryHints, "A Duel generated from Classic level one is still competitive play")
        XCTAssertFalse(store.showsTutorial)
    }

    func testCompletedFirstClassicMazeDoesNotRegainIntroductoryHintsOnReplay() throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults)
        complete(store)
        XCTAssertFalse(store.offersIntroductoryHints)
        XCTAssertFalse(store.showsTutorial)
        store.replay()
        XCTAssertEqual(store.run.level.number, 1)
        XCTAssertFalse(store.hasEnded)
        XCTAssertFalse(store.offersIntroductoryHints, "The completion ledger must prevent replay from renewing free introductory hints")
        XCTAssertFalse(store.showsTutorial)
        store.nextLevel()
        XCTAssertEqual(store.run.level.number, 2)
        XCTAssertTrue(store.offersIntroductoryHints)
        XCTAssertFalse(store.showsTutorial)
        let restored = makeDatedStore(defaults)
        restored.openLevel(1)
        XCTAssertFalse(restored.offersIntroductoryHints)
        XCTAssertFalse(restored.showsTutorial)
    }

    func testFreeCoachingContinuesThroughFiveClassicLevelsAndStopsAtSix() throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults)
        for number in 1...5 {
            XCTAssertEqual(store.run.level.number, number)
            XCTAssertTrue(store.offersIntroductoryHints)
            if number > 1 { XCTAssertFalse(store.showsTutorial) }
            complete(store)
            XCTAssertFalse(store.offersIntroductoryHints)
            store.nextLevel()
        }
        XCTAssertEqual(store.run.level.number, 6)
        XCTAssertFalse(store.offersIntroductoryHints)
        let restored = makeDatedStore(defaults)
        XCTAssertFalse(restored.offersIntroductoryHints)
        restored.openLevel(5)
        XCTAssertFalse(restored.offersIntroductoryHints, "Replaying a completed board does not renew introductory help")
    }

    func testCompletingOtherModesDoesNotConsumeFirstClassicCoaching() throws {
        let store = try makeDatedStore()
        for mode in [GameMode.challenge, .timed] {
            store.switchMode(mode)
            complete(store)
        }
        XCTAssertEqual(store.progress.completedLevels, 2)
        store.switchMode(.endless)
        XCTAssertEqual(store.run.level.number, 1)
        XCTAssertTrue(store.offersIntroductoryHints)
        XCTAssertTrue(store.showsTutorial)
    }

    func testDismissingTutorialPersistsWithoutRemovingFreeHintsOrChangingTheRun() async throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults)
        let before = store.run
        store.dismissTutorial()
        XCTAssertTrue(store.progress.tutorialDismissed)
        XCTAssertFalse(store.showsTutorial)
        XCTAssertTrue(store.offersIntroductoryHints)
        XCTAssertEqual(store.run, before)
        XCTAssertEqual(store.progress.points, 0)

        let restored = makeDatedStore(defaults)
        XCTAssertFalse(restored.showsTutorial)
        XCTAssertTrue(restored.offersIntroductoryHints)
        let ready = await restored.prepareOptimalHint()
        XCTAssertTrue(ready)
        restored.showHint()
        XCTAssertEqual(restored.hint, try XCTUnwrap(restored.run.hintDirection))
        XCTAssertEqual(restored.run.position, before.position)
        XCTAssertEqual(restored.run.painted, before.painted)
        XCTAssertEqual(restored.run.moves, before.moves)
        XCTAssertEqual(restored.progress.points, 0)
    }

    func testDirectionButtonPreferencePersistsBothWaysWithoutDismissingCoaching() throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults)
        XCTAssertFalse(store.progress.directionButtonsEnabled)
        store.setDirectionButtons(true)
        let enabled = makeDatedStore(defaults)
        XCTAssertTrue(enabled.progress.directionButtonsEnabled)
        XCTAssertFalse(enabled.progress.tutorialDismissed)
        XCTAssertTrue(enabled.showsTutorial)
        enabled.setDirectionButtons(false)
        let disabled = makeDatedStore(defaults)
        XCTAssertFalse(disabled.progress.directionButtonsEnabled)
        XCTAssertFalse(disabled.progress.tutorialDismissed)
        XCTAssertEqual(disabled.run, store.run)
        XCTAssertEqual(disabled.progress.points, store.progress.points)
    }

    func testBlockedDirectionsGiveFeedbackWithoutMovesClockEventsOrCoins() throws {
        let defaults = try makeGameDefaults()
        var uptime = 0.0
        let store = makeDatedStore(defaults, uptime: { uptime })
        var events: [GameMoveEvent] = []
        let subscription = store.moveEvents.sink { events.append($0) }
        defer { subscription.cancel() }
        for mode in GameMode.allCases {
            store.switchMode(mode)
            let blocked = try blockedDirection(in: store)
            let before = store.run
            let clock = store.clock
            let coins = store.progress.points
            for _ in 0..<3 { store.move(blocked, for: store.inputID) }
            uptime += 100
            store.tick()
            XCTAssertEqual(store.blockedDirection, blocked)
            XCTAssertEqual(store.run, before)
            XCTAssertEqual(store.run.moves, 0)
            XCTAssertEqual(store.clock, clock)
            XCTAssertFalse(store.clock?.hasStarted == true)
            XCTAssertFalse(store.clockRunning)
            XCTAssertEqual(store.progress.points, coins)
            XCTAssertTrue(events.isEmpty)
        }
    }

    func testSuccessfulMoveHintAndReplayClearBlockedFeedback() async throws {
        let store = try makeDatedStore()
        let initialBlocked = try blockedDirection(in: store)
        store.move(initialBlocked)
        XCTAssertEqual(store.blockedDirection, initialBlocked)
        let ready = await store.prepareOptimalHint()
        XCTAssertTrue(ready)
        store.showHint()
        XCTAssertNil(store.blockedDirection)
        XCTAssertNotNil(store.hint)

        store.move(initialBlocked)
        XCTAssertEqual(store.blockedDirection, initialBlocked)
        store.move(try XCTUnwrap(store.run.hintDirection))
        XCTAssertEqual(store.run.moves, 1)
        XCTAssertNil(store.blockedDirection)
        XCTAssertNil(store.hint)

        let nextBlocked = try blockedDirection(in: store)
        store.move(nextBlocked)
        XCTAssertEqual(store.blockedDirection, nextBlocked)
        store.replay()
        XCTAssertNil(store.blockedDirection)
        XCTAssertEqual(store.run.moves, 0)
    }

    func testStaleAndPausedInputsCannotSetBlockedFeedback() throws {
        for gate in 0..<5 {
            let store = try makeDatedStore()
            let blocked = try blockedDirection(in: store)
            let previousRunInput = store.inputID
            store.replay()
            store.move(blocked, for: previousRunInput)
            XCTAssertNil(store.blockedDirection, "A stale run must not produce feedback on its replacement")
            let beforePause = store.inputID
            switch gate {
            case 0: store.setActivity(modal: true)
            case 1: store.setActivity(active: false)
            case 2: store.setActivity(visible: false)
            case 3: store.beginReward()
            default: store.setPresentationReady(false, for: store.runID)
            }
            XCTAssertFalse(store.acceptsGameplayInput)
            store.move(blocked, for: store.inputID)
            XCTAssertNil(store.blockedDirection, "Current-session input is still rejected while gate \(gate) is closed")
            switch gate {
            case 0: store.setActivity(modal: false)
            case 1: store.setActivity(active: true)
            case 2: store.setActivity(visible: true)
            case 3: store.finishReward()
            default: store.setPresentationReady(true, for: store.runID)
            }
            XCTAssertTrue(store.acceptsGameplayInput)
            store.move(blocked, for: beforePause)
            XCTAssertNil(store.blockedDirection, "A pre-pause touch must not produce feedback after resuming")
            XCTAssertEqual(store.run.moves, 0)
            store.move(blocked, for: store.inputID)
            XCTAssertEqual(store.blockedDirection, blocked, "Fresh active input still gives useful blocked-direction feedback")
        }
    }

    private func blockedDirection(in store: GameStore) throws -> MoveDirection {
        try XCTUnwrap(MoveDirection.allCases.first {
            MazeSolver.path(from: store.run.position, direction: $0, in: store.run.level.openCells).isEmpty
        })
    }

    private func complete(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) {
        let mazeCount = store.isTimeRush ? store.timeRushMazeCount : 1
        for index in 0..<mazeCount {
            playSolution(store, file: file, line: line)
            if index < mazeCount - 1 {
                XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID), file: file, line: line)
            }
        }
        XCTAssertTrue(store.hasEnded, file: file, line: line)
    }
}
#endif
