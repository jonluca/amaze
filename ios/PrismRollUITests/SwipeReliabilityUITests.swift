import XCTest

@MainActor
final class SwipeReliabilityUITests: XCTestCase {
    func testLongStraightDragAndHoldProducesOneMove() throws {
        let app = launchGame()

        let board = app.mazeBoard
        XCTAssertTrue(board.waitForExistence(timeout: 15))
        XCTAssertEqual(app.levelTitle.label, "Level 1")
        XCTAssertEqual(app.moveCount, "0 moves")
        app.buttons["reward_hint"].tap()

        let before = try position(of: board)
        let distance = min(board.frame.width, board.frame.height) * 0.35
        let vector = try Swipe(hint: app.staticTexts["playInstructions"].label).offset(distance)
        let origin = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.2, thenDragTo: origin.withOffset(vector),
                     withVelocity: XCUIGestureVelocity(rawValue: 60), thenHoldForDuration: 1)

        let after = try position(of: board)
        XCTAssertTrue(after.row != before.row || after.column != before.column,
                      "The slow drag must move the ball")
        XCTAssertEqual(app.moveCount, "1 move",
                       "Continued travel and holding in one direction must preserve a single move")
        XCTAssertEqual(app.levelTitle.label, "Level 1")

        capture(app, "long-straight-drag-and-hold-single-move")
    }

    func testAngledFlicksKeepHorizontalAndVerticalBoardAxes() throws {
        let app = launchGame()
        let board = app.mazeBoard
        var verified = Set<Swipe>()

        for _ in 0..<32 {
            let title = app.levelTitle.label
            let direction = try app.requestHint()
            let before = try position(of: board)
            let drift: CGFloat = direction == .right || direction == .up ? 8 : -8
            let origin = app.levelTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            direction.flick(from: origin, distance: 32, drift: drift, duration: 0, velocity: 2_500)
            if app.waitForMazeAdvanceAfterCompletion(from: title) || app.levelTitle.label != title { continue }
            let after = try position(of: board)
            switch direction {
            case .right:
                XCTAssertEqual(after.row, before.row)
                XCTAssertGreaterThan(after.column, before.column)
            case .left:
                XCTAssertEqual(after.row, before.row)
                XCTAssertLessThan(after.column, before.column)
            case .down:
                XCTAssertEqual(after.column, before.column)
                XCTAssertGreaterThan(after.row, before.row)
            case .up:
                XCTAssertEqual(after.column, before.column)
                XCTAssertLessThan(after.row, before.row)
            }
            verified.insert(direction)
            if verified.count == Swipe.allCases.count { break }
        }
        XCTAssertEqual(verified, Set(Swipe.allCases))
        capture(app, "angled-flicks-verified-on-both-board-axes")
    }

    private func position(of board: XCUIElement) throws -> (row: Int, column: Int) {
        let value = try XCTUnwrap(board.value as? String)
        let numbers = value.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init)
        XCTAssertGreaterThanOrEqual(numbers.count, 2, value)
        return (try XCTUnwrap(numbers.first), try XCTUnwrap(numbers.dropFirst().first))
    }

    func testShortDiagonalFlicksOutsideBoardRegisterAndPreserveNativeControls() throws {
        let app = launchGame()

        let board = app.mazeBoard
        XCTAssertTrue(board.waitForExistence(timeout: 15))
        let title = app.levelTitle
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.label, "Level 1")
        XCTAssertEqual(app.moveCount, "0 moves")
        let hint = try app.requestHint()
        let origin = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        XCTAssertFalse(board.frame.contains(origin.screenPoint), "Exercise the full-screen input surface")

        // A 12:11 diagonal has a clear dominant axis but fell inside the old
        // 1.15 axis-ratio dead zone. XCTest waits between gestures, so this tests
        // recognition of short, fast strokes rather than hardware input throughput.
        hint.flick(from: origin, distance: 12, drift: 11, count: 20, duration: 0, velocity: 2_500)
        XCTAssertEqual(app.moveCount, "20 moves", "Each diagonal flick must register exactly once")
        XCTAssertEqual(title.label, "Level 1")

        let boardState = board.value as? String
        app.buttons["Settings"].tap()
        let done = app.settingsDone
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        done.tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.moveCount, "20 moves", "Native control taps must not add a move")
        XCTAssertEqual(board.value as? String, boardState, "Opening and closing Settings must preserve the run")

        capture(app, "twenty-short-diagonal-flicks")
    }
}
