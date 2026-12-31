import XCTest

@MainActor
final class ResearchUXUITests: XCTestCase {
    func testSoundAndHapticsCanBeDisabledIndependentlyAndPersist() throws {
        let app = launch()
        app.buttons["Settings"].tap()
        let sound = app.switches["soundToggle"]
        let haptics = app.switches["hapticsToggle"]
        XCTAssertTrue(sound.waitForExistence(timeout: 3))
        XCTAssertEqual(sound.value as? String, "1")
        XCTAssertEqual(haptics.value as? String, "1")

        sound.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(sound.value as? String, "0")
        XCTAssertEqual(haptics.value as? String, "1")
        haptics.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(haptics.value as? String, "0")
        XCTAssertEqual(sound.value as? String, "0")
        capture(app, "sound-and-haptics-disabled")
        app.settingsDone.tap()

        try app.moveWithHint()
        XCTAssertEqual(app.moveCount, "1 move")
        app.restoreGame()
        app.buttons["Settings"].tap()
        XCTAssertTrue(sound.waitForExistence(timeout: 3))
        XCTAssertEqual(sound.value as? String, "0")
        XCTAssertEqual(haptics.value as? String, "0")

        sound.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(sound.value as? String, "1")
        XCTAssertEqual(haptics.value as? String, "0")
        haptics.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(haptics.value as? String, "1")
        XCTAssertEqual(sound.value as? String, "1")
    }

    func testCoinShopFreezesTimerAndResumesTheSameRun() throws {
        let app = launch()
        app.modePicker.buttons["Time Rush"].tap()
        try app.moveWithHint()
        assertTimerPauses(in: app, opening: app.buttons["pointsBalance"], closing: app.buttons["coinShopDone"],
                          screenshot: "coin-shop-freezes-time-rush")
    }

    func testFirstMazeTipsAndFreeHintsWorkWithoutDebugHintBypass() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["reward_hint"].label.contains("Free hint"))
        XCTAssertTrue(app.staticTexts["Roll to the wall"].exists)
        app.buttons["hideTutorial"].tap()
        XCTAssertFalse(app.buttons["hideTutorial"].exists)
        app.restoreGame()
        XCTAssertFalse(app.buttons["hideTutorial"].exists)
        try app.moveWithHint()
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["reward_skip"].exists)
        XCTAssertFalse(app.buttons["reward_hint"].label.lowercased().contains("no ad"))
        XCTAssertEqual(app.moveCount, "1 move")
        capture(app, "free-first-maze-hint")
        for mode in ["Time Rush", "Limited Moves"] {
            app.modePicker.buttons[mode].tap()
            XCTAssertFalse(app.buttons["reward_hint"].exists)
            XCTAssertFalse(app.buttons["reward_extraTime"].exists)
            XCTAssertFalse(app.buttons["reward_extraMoves"].exists)
        }
        capture(app, "unavailable-rewards-hidden")
    }

    func testSettingsFreezesTimerAndResumesTheSameRun() throws {
        let app = launch()
        app.modePicker.buttons["Time Rush"].tap()
        try app.moveWithHint()
        assertTimerPauses(in: app, opening: app.buttons["Settings"], closing: app.settingsDone,
                          screenshot: "settings-freezes-time-rush")
    }

    func testNativeDirectionButtonsAvoidDoubleMovesAndPersist() {
        let app = launch()
        app.buttons["hideTutorial"].tap()
        app.buttons["reward_hint"].tap()
        let hint = app.staticTexts["playInstructions"].label
        XCTAssertTrue(hint.hasPrefix("Swipe "))
        let direction = hint.dropFirst(6)
        app.buttons["Settings"].tap()
        let toggle = app.switches["directionButtonsToggle"]
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Done"].tap()
        let button = app.buttons["direction_\(direction)"]
        let controls = app.scrollViews["accessiblePlayControls"]
        if controls.exists {
            for _ in 0..<4 where !button.isHittable { controls.swipeUp() }
        }
        button.tap()
        XCTAssertEqual(app.moveCount, "1 move", "A tap must not also trigger the global swipe handler")
        button.tap()
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(app.staticTexts["playInstructions"].label, "Wall ahead. Try another direction.")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.settingsDone.waitForExistence(timeout: 3))
        app.swipeUp()
        app.settingsDone.tap()
        XCTAssertEqual(app.moveCount, "1 move")
        app.relaunch()
        XCTAssertTrue(app.buttons["direction_up"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.moveCount, "1 move")
        capture(app, "native-direction-buttons")
    }

    private func launch() -> XCUIApplication {
        let app = launchGame()
        XCTAssertFalse(app.buttons["pauseGame"].exists)
        XCTAssertFalse(app.progressIndicators["Maze painted"].exists)
        return app
    }
}
