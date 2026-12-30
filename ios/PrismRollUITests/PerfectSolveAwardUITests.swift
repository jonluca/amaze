import XCTest

final class PerfectSolveAwardUITests: XCTestCase {
    @MainActor
    func testTestFlightCompletionBonusIsInstantAndCanOnlyBeClaimedOnce() {
        continueAfterFailure = false
        let app = launch(testFlight: true)
        app.solveMaze(waitForAdvance: false)
        assertNextLevel(app)
        app.tabBars.buttons["Levels"].tap()
        let bonus = app.buttons["completionBonus_endless_1"]
        XCTAssertTrue(bonus.waitForExistence(timeout: 5))
        XCTAssertFalse(bonus.label.localizedCaseInsensitiveContains("Watch ad"))
        bonus.tap()
        XCTAssertFalse(bonus.exists)
        app.tabBars.buttons["Play"].tap()
        XCTAssertEqual(app.buttons["pointsBalance"].label, "100 coins")
        app.tabBars.buttons["Levels"].tap()
        XCTAssertTrue(app.buttons["journeyLevel_1"].waitForExistence(timeout: 5))
        XCTAssertFalse(bonus.exists)
    }

    @MainActor
    func testOptimalFirstMazeAdvancesAutomaticallyAndKeepsItsAward() {
        let app = launch()
        let moves = app.solveMaze(waitForAdvance: false)
        assertNextLevel(app)
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        app.tabBars.buttons["Levels"].tap()
        // The quick medal can finish during XCTest's gesture synchronization.
        // Its lasting award remains inspectable without slowing real gameplay.
        XCTAssertEqual(app.buttons["journeyLevel_1"].label,
                       "Level 1, unlocked, solved optimally, best \(moves) moves")
        capture(app, "perfect-solve-saved-award")
    }

    @MainActor
    func testSettingsOpenedAtCompletionKeepsProgressionStable() {
        let app = launch()
        app.solveMaze(waitForAdvance: false)
        app.buttons["Settings"].tap()
        let done = app.navigationBars["Settings"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        let dismissedEarly = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !done.exists }, object: nil)
        dismissedEarly.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [dismissedEarly], timeout: 3), .completed,
                       "Completion must not dismiss Settings or skip another level")
        done.tap()
        assertNextLevel(app)
    }

    @MainActor
    func testExtraBacktrackCompletesWithoutAnOptimalAward() {
        let app = launch()
        app.buttons["reward_hint"].tap()
        let first = app.staticTexts["playInstructions"].label
        let reverse = reverseHint(first)
        app.otherElements["mazeBoard"].followHint(first)
        let firstStop = app.otherElements["mazeBoard"].value as? String
        app.otherElements["mazeBoard"].followHint(reverse)
        app.otherElements["mazeBoard"].followHint(first)
        XCTAssertEqual(app.otherElements["mazeBoard"].value as? String, firstStop,
                       "The extra two moves return to identical position and paint")
        XCTAssertEqual(app.staticTexts["moveCount"].label, "3 moves")
        let moves = 3 + app.solveMaze(waitForAdvance: false)
        assertNextLevel(app)
        app.tabBars.buttons["Levels"].tap()
        XCTAssertEqual(app.buttons["journeyLevel_1"].label,
                       "Level 1, unlocked, solved, best \(moves) moves")
    }

    @MainActor
    private func launch(testFlight: Bool = false) -> XCUIApplication {
        let app = launchGame(extra: testFlight ? ["--simulate-testflight"] : [])
        XCTAssertEqual(app.staticTexts["levelTitle"].label, "Level 1")
        return app
    }

    @MainActor
    private func assertNextLevel(_ app: XCUIApplication) {
        let nextLevel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let title = app.staticTexts["levelTitle"]
            return title.exists && title.label == "Level 2"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nextLevel], timeout: 8), .completed)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
        XCTAssertFalse(app.otherElements["perfectSolveAward"].exists)
        XCTAssertTrue(app.buttons.matching(identifier: "pointsBalance").firstMatch.label.contains("50"))
    }
}
