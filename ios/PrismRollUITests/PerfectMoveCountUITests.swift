import XCTest

@MainActor
final class PerfectMoveCountUITests: XCTestCase {
    func testClassicUndoRestoresPaintAndPerfectTargetOneMoveAtATime() throws {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.mazeBoard
        let start = try XCTUnwrap(board.value as? String)
        let target = app.perfectCount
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

    func testClassicCrownTracksDetoursAndResetsOnRestart() {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.mazeBoard
        let target = app.perfectCount
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        board.swipeRight(velocity: .fast)
        XCTAssertEqual(app.moveCount, "1 move", "A wall costs no moves")
        XCTAssertEqual(target.value as? String, "1 extra move")
        board.swipeLeft(velocity: .fast)
        waitForExtraMoves("2 extra moves", on: target)
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        capture(app, "classic-extra-moves")

        app.buttons["Restart level"].tap()
        app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch.tap()
        XCTAssertEqual(app.moveCount, "0 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        board.swipeDown(velocity: .fast)
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(target.value as? String ?? "", "")
    }

    func testDisablingExtraMovesPreservesTheClassicTargetOnRelaunch() {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.mazeBoard
        let target = app.perfectCount
        board.swipeRight(velocity: .fast)
        waitForExtraMoves("1 extra move", on: target)
        app.buttons["Settings"].tap()
        let toggle = app.switches["perfectFeedbackToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.settingsDone.tap()
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(target.value as? String ?? "", "")
        app.restoreGame()
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(target.value as? String ?? "", "")
        app.buttons["Settings"].tap()
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.settingsDone.tap()
        waitForExtraMoves("1 extra move", on: target)
    }

    private func waitForExtraMoves(_ value: String, on target: XCUIElement) {
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    private func launchClassic(_ number: Int, minimum: Int) -> XCUIApplication {
        let app = launchGame(extra: ["--no-ads", "--ui-test-level", String(number)] + englishLocale)
        XCTAssertEqual(app.levelTitle.label, "Level \(number.formatted(.number.locale(Locale(identifier: "en_US"))))")
        // A bundled count must appear with the first board, without a solver wait.
        XCTAssertTrue(app.perfectCount.exists)
        XCTAssertEqual(app.perfectCount.label, "Perfect: \(minimum) moves")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "perfectMoveCountLoading").firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "retryPerfectMoveCount").firstMatch.exists)
        return app
    }

    func testReplacementLevelsHaveBundledCountsAndPlayableOptimalHints() throws {
        for (number, minimum) in [(8, 26), (72, 62)] {
            let app = launchClassic(number, minimum: minimum)
            let opening = try optimalHint(in: app)
            capture(app, "replacement-perfect-count-level-\(number)")
            opening.perform(on: app.mazeBoard)
            XCTAssertEqual(app.moveCount, "1 move")
            XCTAssertEqual(app.perfectCount.label, "Perfect: \(minimum) moves")
            app.terminate()
        }
    }

    func testBundledPerfectCountsAppearOnTheFirstAndThousandthLevel() {
        for (number, minimum) in [(1, 8), (1_000, 88)] {
            let app = launchClassic(number, minimum: minimum)
            capture(app, "bundled-perfect-count-level-\(number)")
            app.terminate()
        }
    }

    func testOptimalHintIsReadyAfterBacktracking() throws {
        let app = launchGame(extra: ["--no-ads"])
        let board = app.mazeBoard
        let target = app.perfectCount
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let targetLabel = target.label
        let opening = try optimalHint(in: app)
        try app.backtrack(opening)
        XCTAssertEqual(target.label, targetLabel, "The level target stays fixed after a detour")
        let next = try optimalHint(in: app)
        XCTAssertEqual(app.staticTexts["playInstructions"].label, next.rawValue)

        capture(app, "optimal-hint-after-backtracking")
        next.perform(on: board)
        XCTAssertEqual(app.moveCount, "4 moves", "The new hint must be legal from the live position")
    }

    func testClassicTargetStaysFixedDuringPlayAndIsScopedToClassic() throws {
        let app = launchGame(extra: ["--no-ads"])
        let target = app.perfectCount
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.moveCount, "0 moves")
        capture(app, "classic-perfect-move-target")

        try app.moveWithHint()
        XCTAssertEqual(app.moveCount, "1 move")
        XCTAssertEqual(target.label, "Perfect: 8 moves", "The target is for the whole level, not remaining moves")

        let modes = app.modePicker
        for mode in ["Time Rush", "Limited Moves"] {
            modes.buttons[mode].tap()
            XCTAssertFalse(target.exists)
            XCTAssertFalse(app.buttons["undoMove"].exists)
        }
        modes.buttons["Classic"].tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.moveCount, "1 move")

        app.buttons["Restart level"].tap()
        app.alerts.buttons.matching(identifier: "confirmRestart").firstMatch.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, "Perfect: 8 moves")
        XCTAssertEqual(app.moveCount, "0 moves")
    }

    private func optimalHint(in app: XCUIApplication) throws -> Swipe {
        let button = app.buttons["reward_hint"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        button.tap()
        let instructions = app.staticTexts["playInstructions"]
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label IN %@", Swipe.allCases.map(\.rawValue)),
            object: instructions
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed)
        return try Swipe(hint: instructions.label)
    }
}
