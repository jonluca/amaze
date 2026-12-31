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
        store.openDuel(seed: 1)
        XCTAssertEqual(store.run.level.number, 1)
        XCTAssertFalse(store.offersIntroductoryHints, "A Duel generated from Classic level one is still competitive play")
        XCTAssertFalse(store.showsTutorial)
    }

    func testCompletedFirstClassicMazeDoesNotRegainIntroductoryHintsOnReplay() throws {
        let defaults = try makeGameDefaults()
        let store = makeDatedStore(defaults)
        playThroughLevel(store)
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
            XCTAssertEqual(store.showsTutorial, number == 1)
            playThroughLevel(store)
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
            playThroughLevel(store)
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
        let clock = GameClock()
        let store = makeDatedStore(try makeGameDefaults(), uptime: clock.now)
        var events: [GameMoveEvent] = []
        let subscription = store.moveEvents.sink { events.append($0) }
        defer { subscription.cancel() }
        for mode in GameMode.allCases {
            store.switchMode(mode)
            let blocked = try blockedDirection(in: store)
            let before = store.run
            let beforeClock = store.clock
            let coins = store.progress.points
            for _ in 0..<3 { store.move(blocked, for: store.inputID) }
            clock.tick(store, after: 100)
            XCTAssertEqual(store.blockedDirection, blocked)
            XCTAssertEqual(store.run, before)
            XCTAssertEqual(store.run.moves, 0)
            XCTAssertEqual(store.clock, beforeClock)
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
        for gate in GamePause.allCases {
            let store = try makeDatedStore()
            let blocked = try blockedDirection(in: store)
            let previousRunInput = store.inputID
            store.replay()
            store.move(blocked, for: previousRunInput)
            XCTAssertNil(store.blockedDirection, "A stale run must not produce feedback on its replacement")
            let beforePause = store.inputID
            gate.set(true, on: store)
            XCTAssertFalse(store.acceptsGameplayInput)
            store.move(blocked, for: store.inputID)
            XCTAssertNil(store.blockedDirection, "Current-session input is still rejected while gate \(gate) is closed")
            gate.set(false, on: store)
            XCTAssertTrue(store.acceptsGameplayInput)
            store.move(blocked, for: beforePause)
            XCTAssertNil(store.blockedDirection, "A pre-pause touch must not produce feedback after resuming")
            XCTAssertEqual(store.run.moves, 0)
            store.move(blocked, for: store.inputID)
            XCTAssertEqual(store.blockedDirection, blocked, "Fresh active input still gives useful blocked-direction feedback")
        }
    }
}
#endif
