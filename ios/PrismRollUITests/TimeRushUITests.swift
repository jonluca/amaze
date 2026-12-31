import XCTest

@MainActor
final class TimeRushUITests: XCTestCase {
    func testSharedCountdownAdvancesMazesAndPreservesRoundUntilRestart() {
        let app = launchGame()
        let board = app.mazeBoard
        XCTAssertFalse(app.buttons["pauseGame"].exists)
        XCTAssertFalse(app.progressIndicators["Maze painted"].exists)
        app.modePicker.buttons["Time Rush"].tap()
        assertStage(app, "Maze 1 of 5")
        XCTAssertEqual(app.levelTitle.label, "Round 1")
        let initialBudget = remainingSeconds(app)
        XCTAssertEqual(initialBudget, 55, "A fresh round uses the tighter clock")

        // Executable route from TimeRushCourse.generate(number: 1).levels[0].
        // Real touch input exercises the transition without debug completion or ads.
        let opening: [Swipe] = [.left, .down, .right, .left, .down, .right, .up, .down,
                                .left, .up, .right, .down, .right]
        func flick(_ direction: Swipe) {
            direction.flick(from: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), distance: 36)
        }
        for direction in opening { flick(direction) }
        XCTAssertEqual(app.moveCount, "\(opening.count) moves")
        let secondsBeforeFinalSlide = remainingSeconds(app)
        XCTAssertGreaterThan(secondsBeforeFinalSlide, 0)
        XCTAssertLessThan(secondsBeforeFinalSlide, initialBudget)
        flick(.down)

        assertStage(app, "Maze 2 of 5")
        XCTAssertEqual(app.levelTitle.label, "Round 1")
        XCTAssertEqual(app.moveCount, "0 moves")
        XCTAssertGreaterThan(remainingSeconds(app), 0)
        XCTAssertLessThanOrEqual(remainingSeconds(app), secondsBeforeFinalSlide,
                                 "The second maze must retain the round's elapsed time")
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        XCTAssertFalse(app.buttons["Keep rolling"].exists)
        XCTAssertFalse(app.buttons["retryLevel"].exists)
        capture(app, "time-rush-second-maze-shared-clock")

        // The next deterministic maze begins with a rightward slide. Leave real paint
        // behind so navigation must preserve both the stage and its current board.
        flick(.right)
        XCTAssertEqual(app.moveCount, "1 move")
        let paintedBoard = board.value as? String
        XCTAssertNotNil(paintedBoard)
        assertTimerPauses(in: app, opening: app.buttons["Settings"], closing: app.settingsDone,
                          screenshot: "time-rush-settings-mid-round")
        assertStage(app, "Maze 2 of 5")
        XCTAssertEqual(board.value as? String, paintedBoard)

        let secondsBeforeJourney = remainingSeconds(app)
        app.tabBars.buttons["Levels"].tap()
        let sameRound = app.buttons["journeyLevel_1"]
        XCTAssertTrue(sameRound.waitForExistence(timeout: 3))
        XCTAssertEqual(sameRound.label, "Round 1, unlocked, not solved")
        sameRound.tap()
        assertStage(app, "Maze 2 of 5")
        XCTAssertEqual(app.levelTitle.label, "Round 1")
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(board.value as? String, paintedBoard)
        XCTAssertLessThanOrEqual(remainingSeconds(app), secondsBeforeJourney)
        assertClockResumes(app, from: app.staticTexts["timeRemaining"].label)
        XCTAssertGreaterThan(remainingSeconds(app), 0)
        capture(app, "time-rush-journey-resumes-second-maze")

        app.buttons["Restart round"].tap()
        let restart = app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch
        XCTAssertTrue(restart.waitForExistence(timeout: 3))
        restart.tap()
        assertStage(app, "Maze 1 of 5")
        XCTAssertEqual(app.levelTitle.label, "Round 1")
        XCTAssertEqual(app.moveCount, "0 moves")
        XCTAssertEqual(remainingSeconds(app), initialBudget)
        XCTAssertFalse(app.buttons["retryLevel"].exists)
        capture(app, "time-rush-restart-resets-entire-round")
    }

    private func assertStage(_ app: XCUIApplication, _ expected: String) {
        let stage = app.staticTexts["timeRushStage"]
        let reachesStage = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expected), object: stage
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reachesStage], timeout: 5), .completed)
        XCTAssertEqual(stage.label, expected)
    }
}
