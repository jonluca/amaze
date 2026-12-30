import XCTest

final class AutoAdvanceUITests: XCTestCase {
    @MainActor
    func testThreeClassicLevelsAdvanceWithoutAContinueButton() {
        let app = launchGame()
        XCTAssertFalse(app.buttons["pauseGame"].exists)
        XCTAssertFalse(app.progressIndicators["Maze painted"].exists)
        for level in 1...3 {
            let title = String(format: "Level %d", level)
            XCTAssertEqual(app.staticTexts["levelTitle"].label, title)
            app.solveMaze()
            XCTAssertEqual(app.staticTexts["levelTitle"].label, String(format: "Level %d", level + 1))
            XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
            XCTAssertTrue(app.buttons.matching(identifier: "pointsBalance").firstMatch.label.contains("\(level * 50)"))
        }
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        app.tabBars.buttons["Levels"].tap()
        XCTAssertFalse(app.buttons["completionBonus_endless_1"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.tabBars.buttons["Play"].tap()
        XCTAssertEqual(app.staticTexts["levelTitle"].label, "Level 4")
        capture(app, "three-levels-advanced-automatically")
    }

    @MainActor
    func testTenPointFlicksCanReverseRepeatedlyOutsideTheBoard() {
        let app = launchGame()
        app.buttons["reward_hint"].tap()
        let hint = app.staticTexts["playInstructions"].label
        let origin = app.staticTexts["levelTitle"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let vector: CGVector
        switch hint {
        case "Swipe up": vector = CGVector(dx: 0, dy: -10)
        case "Swipe down": vector = CGVector(dx: 0, dy: 10)
        case "Swipe left": vector = CGVector(dx: -10, dy: 0)
        case "Swipe right": vector = CGVector(dx: 10, dy: 0)
        default: XCTFail("Missing hint"); return
        }
        for index in 0..<20 {
            let sign: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            origin.press(forDuration: 0.001,
                         thenDragTo: origin.withOffset(CGVector(dx: vector.dx * sign, dy: vector.dy * sign)),
                         withVelocity: XCUIGestureVelocity(rawValue: 2_500), thenHoldForDuration: 0)
        }
        XCTAssertEqual(app.staticTexts["moveCount"].label, "20 moves")
        XCTAssertFalse(app.buttons["nextLevel"].exists)
    }
}
