import XCTest

@MainActor
final class MilestoneProgressionUITests: XCTestCase {
    func testClaimAdvancesFromFiveToTwentyFiveInlineAndSurvivesRelaunch() throws {
        let app = launchGame(extra: englishLocale)
        for level in 1...5 {
            XCTAssertEqual(app.levelTitle.label, "Level \(level)")
            try app.solveMaze()
            XCTAssertEqual(app.levelTitle.label, "Level \(level + 1)")
        }
        let startingCoins = balance(in: app)

        openMilestones(in: app)
        XCTAssertEqual(app.staticTexts["milestoneTarget-levels"].label, "Finish 5 levels in any mode")
        let claim = app.buttons["claimMilestone-first-five"]
        for _ in 0..<5 where !claim.isHittable { app.swipeUp() }
        XCTAssertTrue(claim.isEnabled)
        capture(app, "milestone-five-ready-to-claim")
        claim.tap()

        let nextGoal = app.staticTexts["milestoneTarget-levels"]
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            nextGoal.exists && nextGoal.label == "Finish 25 levels in any mode"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 5), .completed)
        XCTAssertFalse(app.alerts.firstMatch.exists, "Claiming should update the row without a confirmation popup")
        XCTAssertFalse(app.buttons["claimMilestone-first-five"].exists)
        XCTAssertFalse(app.buttons["claimMilestone-twenty-five"].isEnabled)
        XCTAssertEqual(balance(in: app), startingCoins + 75)
        capture(app, "milestone-advances-inline-to-twenty-five")

        app.relaunch(arguments: ["--no-ads"] + englishLocale)
        XCTAssertTrue(app.mazeBoard.waitForExistence(timeout: 15))
        XCTAssertEqual(balance(in: app), startingCoins + 75)
        openMilestones(in: app)
        XCTAssertEqual(app.staticTexts["milestoneTarget-levels"].label, "Finish 25 levels in any mode")
        XCTAssertFalse(app.buttons["claimMilestone-first-five"].exists)
        XCTAssertFalse(app.buttons["claimMilestone-twenty-five"].isEnabled)
        capture(app, "milestone-next-tier-persists-after-relaunch")
    }

    private func openMilestones(in app: XCUIApplication) {
        app.tabBars.buttons["Challenges"].tap()
        let goal = app.staticTexts["milestoneTarget-levels"]
        app.scrollTo(goal, maxSwipes: 6)
    }

    private func balance(in app: XCUIApplication) -> Int {
        let label = app.buttons["pointsBalance"].label
        guard let value = Int(label.filter(\.isNumber)) else {
            XCTFail("Missing wallet amount: \(label)")
            return -1
        }
        return value
    }
}
