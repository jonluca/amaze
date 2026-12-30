import XCTest

final class PerfectMoveCountUITests: XCTestCase {
    @MainActor
    func testClassicUndoRestoresPaintAndPerfectTargetOneMoveAtATime() throws {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.otherElements["mazeBoard"]
        let start = try XCTUnwrap(board.value as? String)
        let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
        let moves = app.staticTexts["moveCount"]
        let undo = app.buttons["undoMove"]
        XCTAssertEqual(undo.label, "Undo move")
        XCTAssertFalse(undo.isEnabled)

        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        let firstStop = try XCTUnwrap(board.value as? String)
        XCTAssertNotEqual(firstStop, start)
        XCTAssertTrue(undo.isEnabled)
        board.swipeRight(velocity: .fast) // Blocked swipes must not consume an undo.
        board.swipeLeft(velocity: .fast)
        waitForExtraMoves("2 extra moves", on: target)
        XCTAssertNotEqual(board.value as? String, start, "Returning to the start leaves the top row painted")

        undo.tap()
        waitForExtraMoves("1 extra move", on: target)
        XCTAssertEqual(board.value as? String, firstStop)
        XCTAssertEqual(moves.label, "1 move")
        undo.tap()
        XCTAssertEqual(board.value as? String, start)
        XCTAssertEqual(moves.label, "0 moves")
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        XCTAssertFalse(undo.isEnabled)

        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        undo.tap()
        board.swipeDown(velocity: .fast)
        XCTAssertEqual(moves.label, "1 move")
        XCTAssertEqual(target.value as? String ?? "", "")
        XCTAssertTrue(undo.isEnabled, "A perfect move can also be undone")
    }

    @MainActor
    func testClassicCrownTracksDetoursAndResetsOnRestart() {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.otherElements["mazeBoard"]
        let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        board.swipeRight(velocity: .fast)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move", "A wall costs no moves")
        XCTAssertEqual(target.value as? String, "1 extra move")
        board.swipeLeft(velocity: .fast)
        waitForExtraMoves("2 extra moves", on: target)
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        capture(app, "classic-extra-moves")

        app.buttons["Restart level"].tap()
        app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch.tap()
        XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        board.swipeDown(velocity: .fast)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move")
        XCTAssertEqual(target.value as? String ?? "", "")
    }

    @MainActor
    func testDisablingExtraMovesPreservesTheClassicTargetOnRelaunch() {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.otherElements["mazeBoard"]
        let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        app.buttons["Settings"].tap()
        let toggle = app.switches["perfectFeedbackToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.navigationBars["Settings"].buttons["Done"].tap()
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        app.terminate()
        app.launchArguments = ["--no-ads"]
        app.launch()
        XCTAssertTrue(board.waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move")
        XCTAssertEqual(target.value as? String ?? "", "")
        app.buttons["Settings"].tap()
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
        waitForExtraMoves("1 extra move", on: target)
    }

    @MainActor
    private func waitForExtraMoves(_ value: String, on target: XCUIElement) {
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    @MainActor
    func testReplacementLevelsHaveBundledCountsAndPlayableOptimalHints() {
        for (number, minimum) in [(8, 26), (72, 62)] {
            let app = launchGame(extra: ["--no-ads", "--ui-test-level", String(number)] + englishLocale)
            let board = app.otherElements["mazeBoard"]
            XCTAssertEqual(app.staticTexts["levelTitle"].label, "Level \(number)")
            let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
            XCTAssertTrue(target.exists)
            XCTAssertEqual(target.label, "Perfect: \(minimum) moves")
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "perfectMoveCountLoading").firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "retryPerfectMoveCount").firstMatch.exists)
            let opening = optimalHint(in: app)
            capture(app, "replacement-perfect-count-level-\(number)")

            board.followHint(opening)

            XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move")
            XCTAssertEqual(target.label, "Perfect: \(minimum) moves")
            app.terminate()
        }
    }

    @MainActor
    func testBundledPerfectCountsAppearOnTheFirstAndThousandthLevel() {
        for number in [1, 1_000] {
            let app = launchGame(extra: ["--no-ads", "--ui-test-level", String(number)] + englishLocale)
            XCTAssertEqual(app.staticTexts["levelTitle"].label,
                           "Level \(number.formatted(.number.locale(Locale(identifier: "en_US"))))")
            let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch

            // Board readiness is the only wait. A bundled count must be part
            // of its first presentation, without a separate solver wait.
            XCTAssertTrue(target.exists)
            XCTAssertEqual(target.label, number == 1 ? "Perfect: 8 moves" : "Perfect: 88 moves")
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "perfectMoveCountLoading").firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "retryPerfectMoveCount").firstMatch.exists)
            capture(app, "bundled-perfect-count-level-\(number)")
            app.terminate()
        }
    }

    @MainActor
    func testOptimalHintIsReadyAfterBacktracking() {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.otherElements["mazeBoard"]
        let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let targetLabel = target.label
        let opening = optimalHint(in: app)
        board.followHint(opening)
        let reverse = reverseHint(opening)
        board.followHint(reverse)
        board.followHint(opening)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "3 moves")
        XCTAssertEqual(target.label, targetLabel, "The level target stays fixed after a detour")
        let next = optimalHint(in: app)
        XCTAssertTrue(["Swipe up", "Swipe down", "Swipe left", "Swipe right"].contains(next))

        capture(app, "optimal-hint-after-backtracking")
        board.followHint(next)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "4 moves", "The new hint must be legal from the live position")
    }

    @MainActor
    func testClassicTargetStaysFixedDuringPlayAndIsScopedToClassic() {
        let app = launchGame(extra: ["--no-ads"])
        let target = app.descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
        capture(app, "classic-perfect-move-target")

        app.buttons["reward_hint"].tap()
        app.otherElements["mazeBoard"].followHint(app.staticTexts["playInstructions"].label)
        XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move")
        XCTAssertEqual(target.label, "Perfect: 8 moves", "The target is for the whole level, not remaining moves")

        let modes = app.segmentedControls["modePicker"]
        modes.buttons["Time Rush"].tap()
        XCTAssertFalse(target.exists)
        XCTAssertFalse(app.buttons["undoMove"].exists)
        modes.buttons["Limited Moves"].tap()
        XCTAssertFalse(target.exists)
        XCTAssertFalse(app.buttons["undoMove"].exists)
        modes.buttons["Classic"].tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.staticTexts["moveCount"].label, "1 move")

        app.buttons["Restart level"].tap()
        app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.staticTexts["moveCount"].label, "0 moves")
    }

    @MainActor
    private func optimalHint(in app: XCUIApplication) -> String {
        let button = app.buttons["reward_hint"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        button.tap()
        let instructions = app.staticTexts["playInstructions"]
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label IN %@", ["Swipe up", "Swipe down", "Swipe left", "Swipe right"]),
            object: instructions
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed)
        return instructions.label
    }
}
