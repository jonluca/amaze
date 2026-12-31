import XCTest

@MainActor
final class UXPlaytestUITests: XCTestCase {
    func testJourneyContinuesAndRestartProtectsPaintedPaths() throws {
        let app = launchGame()
        try app.moveWithHint()
        let board = app.mazeBoard
        let painted = board.value as? String
        XCTAssertEqual(app.moveCount, "1 move")

        app.tabBars.buttons["Levels"].tap()
        app.buttons["journeyLevel_1"].tap()
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(board.value as? String, painted)

        app.buttons["Restart level"].tap()
        XCTAssertTrue(app.alerts.buttons.matching(identifier: "cancelRestart").firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons.matching(identifier: "cancelRestart").firstMatch.tap()
        XCTAssertEqual(board.value as? String, painted)
        XCTAssertEqual(app.moveCount, "1 move")

        app.buttons["Restart level"].tap()
        app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch.tap()
        XCTAssertEqual(app.moveCount, "0 moves")
        XCTAssertNotEqual(board.value as? String, painted)
        try app.moveWithHint()
        XCTAssertEqual(app.moveCount, "1 move")
        capture(app, "journey-resume-and-restart")
    }

    func testRestartPromptPausesTimeRush() throws {
        let app = launchGame()
        app.modePicker.buttons["Time Rush"].tap()
        try app.moveWithHint()
        app.buttons["Restart round"].tap()
        XCTAssertTrue(app.alerts.buttons.matching(identifier: "cancelRestart").firstMatch.waitForExistence(timeout: 3))
        let remaining = app.staticTexts["timeRemaining"].label
        let paused = NSPredicate { _, _ in app.staticTexts["timeRemaining"].label != remaining }
        let noCountdown = XCTNSPredicateExpectation(predicate: paused, object: nil)
        noCountdown.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [noCountdown], timeout: 2), .completed)
        app.alerts.buttons.matching(identifier: "cancelRestart").firstMatch.tap()
        XCTAssertEqual(app.moveCount, "1 move")
        assertClockResumes(app, from: remaining)
    }

    func testDailyReplayStartsANewRunWithoutPayingTwice() throws {
        let app = launchGame()
        app.tabBars.buttons["Challenges"].tap()
        app.buttons["playDaily"].tap()
        try app.solveMaze()
        let coins = app.wallet.label
        XCTAssertTrue(coins.contains("100"))
        app.tabBars.buttons["Challenges"].tap()
        XCTAssertEqual(app.buttons["playDaily"].label, "Replay daily maze")
        app.buttons["playDaily"].tap()
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        XCTAssertEqual(app.moveCount, "0 moves")
        try app.solveMaze()
        XCTAssertEqual(app.wallet.label, coins)
        capture(app, "daily-replayed-without-duplicate-coins")
    }

    func testSkinPurchaseCancellationAndEquippingStayInCollection() {
        let app = launchGame(extra: ["--ui-test-coins", "500"])
        app.tabBars.buttons["Collection"].tap()
        let skin = app.buttons["skin_mint"]
        XCTAssertTrue(skin.waitForExistence(timeout: 3))
        let wallet = app.wallet
        skin.tap()
        app.alerts.buttons.matching(identifier: "cancelSkinUnlock").firstMatch.tap()
        XCTAssertTrue(wallet.label.contains("500"))
        skin.tap()
        app.alerts.buttons.matching(identifier: "confirmSkinUnlock").firstMatch.tap()
        XCTAssertTrue(wallet.label.contains("0"))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let firstBall = app.buttons["skin_coral"]
        XCTAssertTrue(firstBall.exists)
        firstBall.tap()
        XCTAssertTrue(firstBall.label.contains("equipped"))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(wallet.label.contains("0"))
        capture(app, "collection-unlock-and-equip")
    }

    func testLargeTextKeepsAllModesPlayableAndUnavailableRewardsHidden() throws {
        let app = launchGame(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        let board = app.mazeBoard
        XCTAssertGreaterThan(board.frame.height, 100)
        let cases = [("Classic", "free hint", "reward_skip"), ("Time Rush", "watch ad", "reward_extraTime"),
                     ("Limited Moves", "watch ad", "reward_extraMoves")]
        for (mode, hintLabel, hiddenReward) in cases {
            let controls = app.scrollViews["accessiblePlayControls"]
            if controls.exists {
                for _ in 0..<4 where !app.modePicker.isHittable { controls.swipeDown() }
            }
            app.modePicker.buttons[mode].tap()
            let hint = app.buttons["reward_hint"]
            if controls.exists {
                for _ in 0..<4 where !hint.isHittable { controls.swipeUp() }
            }
            XCTAssertTrue(hint.isHittable)
            XCTAssertTrue(hint.label.lowercased().contains(hintLabel))
            XCTAssertFalse(app.buttons[hiddenReward].exists)
            try app.moveWithHint()
            XCTAssertTrue(board.isHittable)
        }
        capture(app, "large-text-play")
    }
}
