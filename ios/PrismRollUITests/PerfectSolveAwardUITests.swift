import XCTest

@MainActor
final class PerfectSolveAwardUITests: XCTestCase {
    func testTestFlightCompletionBonusIsInstantAndCanOnlyBeClaimedOnce() throws {
        continueAfterFailure = false
        let app = launch(testFlight: true)
        try app.solveMaze(waitForAdvance: false)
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

    func testOptimalFirstMazeAdvancesAutomaticallyAndKeepsItsAward() throws {
        let app = launch()
        let moves = try app.solveMaze(waitForAdvance: false)
        assertNextLevel(app)
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        app.tabBars.buttons["Levels"].tap()
        // The quick medal can finish during XCTest's gesture synchronization.
        // Its lasting award remains inspectable without slowing real gameplay.
        XCTAssertEqual(app.buttons["journeyLevel_1"].label,
                       "Level 1, unlocked, solved optimally, best \(moves) moves")
        capture(app, "perfect-solve-saved-award")
    }

    func testSettingsOpenedAtCompletionKeepsProgressionStable() throws {
        let app = launch()
        try app.solveMaze(waitForAdvance: false)
        app.buttons["Settings"].tap()
        let done = app.settingsDone
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        let dismissedEarly = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !done.exists }, object: nil)
        dismissedEarly.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [dismissedEarly], timeout: 3), .completed,
                       "Completion must not dismiss Settings or skip another level")
        done.tap()
        assertNextLevel(app)
    }

    func testExtraBacktrackCompletesWithoutAnOptimalAward() throws {
        let app = launch()
        try app.backtrack(app.requestHint())
        let moves = try app.solveMaze(waitForAdvance: false) + 3
        assertNextLevel(app)
        app.tabBars.buttons["Levels"].tap()
        XCTAssertEqual(app.buttons["journeyLevel_1"].label,
                       "Level 1, unlocked, solved, best \(moves) moves")
    }

    private func launch(testFlight: Bool = false) -> XCUIApplication {
        let app = launchGame(extra: testFlight ? ["--simulate-testflight"] : [])
        XCTAssertEqual(app.levelTitle.label, "Level 1")
        return app
    }

    private func assertNextLevel(_ app: XCUIApplication) {
        let nextLevel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let title = app.levelTitle
            return title.exists && title.label == "Level 2"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nextLevel], timeout: 8), .completed)
        XCTAssertEqual(app.moveCount, "0 moves")
        XCTAssertFalse(app.otherElements["perfectSolveAward"].exists)
        XCTAssertTrue(app.wallet.label.contains("50"))
    }
}
