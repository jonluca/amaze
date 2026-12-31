import XCTest

@MainActor
final class PrismRollUITests: XCTestCase {
    func testAccessibilityTextKeepsBoardAndControlsReachable() {
        let app = launchGame(extra: largestText)
        let controls = app.scrollViews["accessiblePlayControls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 15), "Use the actual accessibility text-size layout")
        let board = app.mazeBoard
        XCTAssertTrue(board.exists)
        XCTAssertGreaterThan(board.frame.height, 100)
        XCTAssertTrue(app.modePicker.isHittable)
        let restart = app.buttons["Restart level"]
        for _ in 0..<4 where !restart.isHittable { controls.swipeUp() }
        XCTAssertTrue(restart.isHittable)
        restart.tap()
        let hint = app.buttons["reward_hint"]
        for _ in 0..<12 where !hint.isHittable {
            let start = controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.01, thenDragTo: end)
        }
        XCTAssertTrue(hint.isHittable)
        hint.tap()
        XCTAssertTrue(board.isHittable, "Scrolling controls must leave the board available for swipes")
        capture(app, "13-accessibility-text")
    }

    func testShortFlicksOutsideBoardAndNativeControls() throws {
        let app = launchGame()
        XCTAssertTrue(app.levelTitle.waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Play"].exists)
        XCTAssertTrue(app.modePicker.exists)
        let hint = try visibleHint(app)
        let title = app.levelTitle
        XCTAssertTrue(title.exists)
        let origin = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        hint.flick(from: origin, distance: 24, count: 10)
        XCTAssertEqual(app.moveCount, "10 moves", "Short flicks on the heading must register once each")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["hapticsToggle"].waitForExistence(timeout: 3))
        app.swipeUp()
        app.buttons["Done"].tap()
        XCTAssertEqual(app.moveCount, "10 moves", "Settings scrolling must not move the ball")
        app.tabBars.buttons["Collection"].tap()
        XCTAssertTrue(app.buttons["worldPicker"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Play"].tap()
        XCTAssertEqual(app.moveCount, "10 moves")
        app.modePicker.buttons["Time Rush"].tap()
        XCTAssertTrue(app.staticTexts["timeRemaining"].exists)
        XCTAssertEqual(app.moveCount, "0 moves", "A native picker tap must not also swipe the maze")
        capture(app, "12-native-play")
    }

    func testPlayProgressionShopAndRelaunch() throws {
        let app = launchGame(extra: ["--ui-test-coins", "400"])
        capture(app, "01-first-level")
        try app.solveMaze(velocity: .slow)
        XCTAssertEqual(app.levelTitle.label, "Level 2")
        XCTAssertFalse(app.buttons["Keep rolling"].exists)
        XCTAssertTrue(app.wallet.label.contains("450"))
        capture(app, "02-completed")
        try app.solveMaze(velocity: .slow)
        XCTAssertTrue(app.wallet.label.contains("500"))
        app.tabBars.buttons["Collection"].tap()
        XCTAssertTrue(app.buttons["worldPicker"].waitForExistence(timeout: 3))
        capture(app, "03-collection")
        let affordableSkin = app.buttons["skin_mint"]
        XCTAssertTrue(affordableSkin.exists)
        XCTAssertTrue(affordableSkin.label.contains("500 coins"))
        affordableSkin.tap()
        app.alerts.buttons.matching(identifier: "confirmSkinUnlock").firstMatch.tap()
        XCTAssertTrue(app.wallet.label.contains("0"))
        app.relaunch(arguments: ["--no-ads", "--ui-hints"])
        app.tabBars.buttons["Collection"].tap()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'skin_' AND label CONTAINS 'equipped'")).count, 1)
        XCTAssertTrue(app.wallet.label.contains("0"))
        app.tabBars.buttons["Levels"].tap()
        XCTAssertTrue(app.staticTexts["journeyHeading"].waitForExistence(timeout: 3))
        capture(app, "04-journey")
        app.buttons["journeyLevel_1"].tap()
        try app.solveMaze(velocity: .slow)
        XCTAssertTrue(app.wallet.label.contains("0"), "Replay must not farm points")
    }

    func testChallengeAndSettings() throws {
        let app = launchGame()
        app.modePicker.buttons["Limited Moves"].tap()
        XCTAssertTrue(app.otherElements["movesRemaining"].exists)
        capture(app, "05-challenge")
        try app.solveMaze(velocity: .slow)
        XCTAssertEqual(app.levelTitle.label, "Level 2")
        XCTAssertFalse(app.buttons["Keep rolling"].exists)
        capture(app, "06-challenge-complete")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["hapticsToggle"].exists)
        app.switches["hapticsToggle"].tap()
        app.buttons["Done"].tap()
    }

    func testChallengeFailureAndRetry() throws {
        let app = launchGame()
        app.modePicker.buttons["Limited Moves"].tap()
        let budgetLabel = app.otherElements["movesRemaining"].label
        let budget = try XCTUnwrap(budgetLabel.split(separator: " ").first.flatMap { Int($0) })
        XCTAssertGreaterThan(budget, 0)
        let hint = try visibleHint(app)
        let board = app.mazeBoard
        for index in 0..<budget {
            (index.isMultiple(of: 2) ? hint : hint.reverse).perform(on: board, velocity: .default)
        }
        XCTAssertTrue(app.buttons["retryLevel"].exists)
        XCTAssertTrue(app.wallet.label.contains("0"))
        app.buttons["retryLevel"].tap()
        XCTAssertEqual(app.otherElements["movesRemaining"].label, budgetLabel)
        XCTAssertFalse(app.buttons["retryLevel"].exists)
        XCTAssertTrue(board.exists)
    }

    func testTimeRushExpiresAndRetries() throws {
        let app = launchGame(extra: ["--short-timer"])
        app.modePicker.buttons["Time Rush"].tap()
        XCTAssertEqual(app.staticTexts["timeRemaining"].label, "00:02")
        capture(app, "07-time-rush")
        let hint = try visibleHint(app)
        hint.perform(on: app.mazeBoard, velocity: .default)
        XCTAssertTrue(app.staticTexts["Out of time."].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["reward_extraTime"].exists)
        XCTAssertTrue(app.wallet.label.contains("0"))
        capture(app, "08-time-expired")
        app.buttons["retryLevel"].tap()
        XCTAssertEqual(app.staticTexts["timeRemaining"].label, "00:02")
    }

    func testDailyRewardsThemesAndRelaunch() {
        let app = launchGame()
        app.tabBars.buttons["Challenges"].tap()
        XCTAssertTrue(app.buttons["claimDaily"].isEnabled)
        capture(app, "09-daily-challenges")
        app.buttons["claimDaily"].tap()
        app.alerts.buttons["Got it"].tap()
        XCTAssertFalse(app.buttons["claimDaily"].isEnabled)
        XCTAssertTrue(app.wallet.label.contains("25"))
        app.buttons["playDaily"].tap()
        XCTAssertTrue(app.staticTexts["Today’s maze"].exists)
        XCTAssertTrue(app.otherElements["movesRemaining"].exists)
        capture(app, "10-daily-maze")
        app.tabBars.buttons["Collection"].tap()
        app.buttons["worldPicker"].tap()
        app.buttons["theme_timber"].tap()
        if !app.buttons["worldPicker"].exists {
            app.navigationBars.buttons["Collection"].tap()
        }
        app.tabBars.buttons["Play"].tap()
        capture(app, "11-timber-theme")
        app.relaunch()
        XCTAssertTrue(app.staticTexts["Today’s maze"].exists)
        app.tabBars.buttons["Challenges"].tap()
        XCTAssertFalse(app.buttons["claimDaily"].isEnabled)
        XCTAssertTrue(app.wallet.label.contains("25"))
    }

    private func visibleHint(_ app: XCUIApplication) throws -> Swipe {
        app.buttons["reward_hint"].tap()
        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Swipe '")).firstMatch.label
        return try Swipe(hint: label)
    }
}
