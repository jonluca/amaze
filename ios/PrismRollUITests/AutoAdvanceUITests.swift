import XCTest

@MainActor
final class AutoAdvanceUITests: XCTestCase {
    func testThreeClassicLevelsAdvanceWithoutAContinueButton() throws {
        let app = launchGame()
        XCTAssertFalse(app.buttons["pauseGame"].exists)
        XCTAssertFalse(app.progressIndicators["Maze painted"].exists)
        for level in 1...3 {
            let title = String(format: "Level %d", level)
            XCTAssertEqual(app.levelTitle.label, title)
            try app.solveMaze()
            XCTAssertEqual(app.levelTitle.label, String(format: "Level %d", level + 1))
            XCTAssertEqual(app.moveCount, "0 moves")
            XCTAssertTrue(app.wallet.label.contains("\(level * 50)"))
        }
        XCTAssertFalse(app.buttons["nextLevel"].exists)
        app.tabBars.buttons["Levels"].tap()
        XCTAssertFalse(app.buttons["completionBonus_endless_1"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.tabBars.buttons["Play"].tap()
        XCTAssertEqual(app.levelTitle.label, "Level 4")
        capture(app, "three-levels-advanced-automatically")
    }

    func testTenPointFlicksCanReverseRepeatedlyOutsideTheBoard() throws {
        let app = launchGame()
        let hint = try app.requestHint()
        let origin = app.levelTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        hint.flick(from: origin, distance: 10, count: 20, duration: 0.001, velocity: 2_500)
        XCTAssertEqual(app.moveCount, "20 moves")
        XCTAssertFalse(app.buttons["nextLevel"].exists)
    }
}
