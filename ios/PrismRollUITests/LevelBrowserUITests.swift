import XCTest

final class LevelBrowserUITests: XCTestCase {
    @MainActor
    func testPerfectSolveKeepsCrownAndBestMovesAfterRelaunch() {
        let app = launchGame(extra: englishLocale)
        let moves = app.solveMaze()
        openLevels(app)
        let firstLevel = app.buttons["journeyLevel_1"]
        XCTAssertEqual(firstLevel.label, "Level 1, unlocked, solved optimally, best \(moves) moves")
        capture(app, "levels-optimal-crown")

        app.terminate()
        app.launchArguments = ["--no-ads"]
        app.launch()
        XCTAssertTrue(app.otherElements["mazeBoard"].waitForExistence(timeout: 15))
        openLevels(app)
        XCTAssertEqual(firstLevel.label, "Level 1, unlocked, solved optimally, best \(moves) moves")

        app.segmentedControls["modePicker"].buttons["Limited Moves"].tap()
        XCTAssertEqual(firstLevel.label, "Level 1, unlocked, not solved",
                       "Completion and crowns belong to the selected mode")
        app.segmentedControls["modePicker"].buttons["Classic"].tap()
        XCTAssertEqual(firstLevel.label, "Level 1, unlocked, solved optimally, best \(moves) moves")
    }

    @MainActor
    func testExtraBacktrackKeepsSolvedCheckmarkWithoutCrown() {
        let app = launchGame(extra: englishLocale)
        app.buttons["reward_hint"].tap()
        let first = app.staticTexts["playInstructions"].label
        let reverse = reverseHint(first)
        app.otherElements["mazeBoard"].followHint(first)
        app.otherElements["mazeBoard"].followHint(reverse)
        app.otherElements["mazeBoard"].followHint(first)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "3 moves")

        let moves = 3 + app.solveMaze()
        openLevels(app)
        XCTAssertEqual(app.buttons["journeyLevel_1"].label, "Level 1, unlocked, solved, best \(moves) moves")
        capture(app, "levels-solved-checkmark")

        app.terminate()
        app.launchArguments = ["--no-ads"]
        app.launch()
        XCTAssertTrue(app.otherElements["mazeBoard"].waitForExistence(timeout: 15))
        openLevels(app)
        XCTAssertEqual(app.buttons["journeyLevel_1"].label, "Level 1, unlocked, solved, best \(moves) moves")
    }

    @MainActor
    func testBrowseAndJumpToFutureLevelsKeepsThemLocked() {
        let app = launchGame(extra: englishLocale)
        openLevels(app)
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels 1–20")
        XCTAssertTrue(app.buttons["journeyLater"].isEnabled)
        app.buttons["journeyLater"].tap()
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels 21–40")
        XCTAssertEqual(app.buttons["journeyLevel_21"].label, "Level 21, locked, not solved")
        XCTAssertFalse(app.buttons["journeyLevel_21"].isEnabled)

        app.buttons["journeyJump"].tap()
        app.buttons["journeyJumpToNumber"].tap()
        let number = app.alerts.textFields.firstMatch
        XCTAssertTrue(number.waitForExistence(timeout: 3))
        number.typeText("1000")
        app.alerts.buttons["journeyJumpGo"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels \(1_000.formatted())–\(1_019.formatted())")
        XCTAssertEqual(app.buttons["journeyLevel_1000"].label, "Level 1000, locked, not solved")
        XCTAssertFalse(app.buttons["journeyLevel_1000"].isEnabled)
        capture(app, "levels-browse-future")

        app.buttons["journeyJump"].tap()
        app.buttons["Current level"].tap()
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels 1–20")
        XCTAssertTrue(app.buttons["journeyLevel_1"].isEnabled)
        app.buttons["journeyLevel_1"].tap()
        XCTAssertEqual(app.staticTexts["levelTitle"].label, "Level 1")
        XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
    }

    @MainActor
    func testPaginationFitsAtLargestAccessibilityTextSize() {
        let app = launchGame(extra: englishLocale + ["--ui-test-coins", "150000", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        capture(app, "padding-accessibility-play")
        let wallet = app.buttons["pointsBalance"]
        XCTAssertTrue(wallet.isHittable)
        XCTAssertEqual(wallet.label, "150,000 coins")

        app.tabBars.buttons["Levels"].tap()
        let later = app.buttons["journeyLater"]
        for _ in 0..<10 where !later.isHittable { app.swipeUp() }
        XCTAssertTrue(later.isHittable)
        for id in ["journeyEarlier", "journeyJump", "journeyLater"] {
            let button = app.buttons[id]
            XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX + 16)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX - 16)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        XCTAssertFalse(app.staticTexts["Jump to"].exists)
        XCTAssertFalse(app.staticTexts["Later"].exists)
        capture(app, "padding-accessibility-levels")
        later.tap()
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels 21–40")
        app.buttons["journeyEarlier"].tap()
        XCTAssertEqual(app.staticTexts["journeyRange"].label, "Levels 1–20")

        app.tabBars.buttons["Challenges"].tap()
        XCTAssertFalse(app.buttons["findDuel"].exists)
        capture(app, "padding-accessibility-challenges")
        app.buttons["Settings"].tap()
        capture(app, "padding-accessibility-settings")
        for _ in 0..<15 { app.swipeUp() }
        XCTAssertFalse(app.buttons["signInGameCenter"].exists)
        // Sign-in lives on the dedicated Game Center page, not in this Form.
        capture(app, "padding-accessibility-settings-footer")
    }

    @MainActor
    func testCompactTabsKeepWalletAndPaginationReadable() {
        let app = launchGame(extra: englishLocale + ["--ui-test-coins", "150000"])
        for tab in ["Play", "Challenges", "Collection", "Levels"] {
            app.tabBars.buttons[tab].tap()
            let wallet = app.buttons["pointsBalance"]
            XCTAssertTrue(wallet.isHittable)
            XCTAssertEqual(wallet.label, "150,000 coins")
            XCTAssertLessThan(wallet.frame.maxX, app.buttons["Settings"].frame.minX)
            XCTAssertFalse(app.buttons["findDuel"].exists)
            capture(app, "padding-compact-\(tab.lowercased())")
        }
        for id in ["journeyEarlier", "journeyJump", "journeyLater"] {
            let button = app.buttons[id]
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX - 16)
        }
        app.buttons["Settings"].tap()
        capture(app, "padding-compact-settings")
        for _ in 0..<8 { app.swipeUp() }
        XCTAssertFalse(app.buttons["signInGameCenter"].exists)
        // The Game Center entry is now available earlier in this Form.
        capture(app, "padding-compact-settings-footer")
    }

    @MainActor
    private func openLevels(_ app: XCUIApplication) {
        app.tabBars.buttons["Levels"].tap()
        XCTAssertTrue(app.navigationBars["Levels"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["journeyLevel_1"].waitForExistence(timeout: 3))
    }
}
