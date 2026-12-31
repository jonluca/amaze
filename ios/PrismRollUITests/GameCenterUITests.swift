import XCTest

@MainActor
final class GameCenterUITests: XCTestCase {
    func testSignedOutGameCenterShowsProgressAndKeepsSoloPlayAvailable() {
        let app = launch(.offline)
        let originalMoves = app.moveCount
        app.buttons["Settings"].tap()
        let entry = app.buttons["openGameCenter"]
        app.scrollTo(entry, maxSwipes: 8)
        entry.tap()
        XCTAssertTrue(app.buttons["signInGameCenter"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["gameCenterStatus"].label.contains("solo progress is saved"))
        XCTAssertTrue(app.buttons["gameCenterLeaderboards"].exists)
        app.buttons["signInGameCenter"].tap()
        XCTAssertTrue(app.buttons["gameCenterLeaderboards"].exists)
        capture(app, "Game Center signed out")
        app.tabBars.buttons["Play"].tap()
        XCTAssertTrue(app.mazeBoard.waitForExistence(timeout: 5))
        XCTAssertEqual(app.moveCount, originalMoves)
    }

    func testDashboardOpensAndDismissesFromBothDestinations() {
        let app = launch(.authenticated)
        app.tabBars.buttons["Challenges"].tap()
        app.buttons["openGameCenter"].tap()
        XCTAssertTrue(app.buttons["gameCenterLeaderboards"].waitForExistence(timeout: 5))
        app.buttons["gameCenterLeaderboards"].tap()
        XCTAssertTrue(app.buttons["gameCenterDashboardDone"].waitForExistence(timeout: 5))
        app.buttons["gameCenterDashboardDone"].tap()
        let achievements = app.buttons["gameCenterAchievements"]
        app.scrollTo(achievements, maxSwipes: 6)
        achievements.tap()
        XCTAssertTrue(app.buttons["gameCenterDashboardDone"].waitForExistence(timeout: 5))
        app.buttons["gameCenterDashboardDone"].tap()
        XCTAssertTrue(achievements.waitForExistence(timeout: 5))
        capture(app, "Game Center achievements")
        app.tabBars.buttons["Play"].tap()
        XCTAssertTrue(app.mazeBoard.waitForExistence(timeout: 5))
    }

    func testGameCenterSupportsAccessibilityText() {
        let app = launch(.offline, extra: largestText)
        app.tabBars.buttons["Challenges"].tap()
        let entry = app.buttons["openGameCenter"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let signIn = app.buttons["signInGameCenter"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        app.scrollTo(signIn, maxSwipes: 4)
        capture(app, "Game Center accessibility text")
        let achievements = app.buttons["gameCenterAchievements"]
        app.scrollTo(achievements, maxSwipes: 10)
        capture(app, "Game Center accessibility achievements")
    }

    private enum State: String { case offline, authenticated }

    private func launch(_ state: State, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"] + extra
        app.launchEnvironment["PRISM_GAME_CENTER_STATE"] = state.rawValue
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 25))
        return app
    }
}
