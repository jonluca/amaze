import XCTest

@MainActor
extension XCUIApplication {
    var mazeBoard: XCUIElement { otherElements["mazeBoard"] }
    var modePicker: XCUIElement { segmentedControls["modePicker"] }
    var levelTitle: XCUIElement { staticTexts["levelTitle"] }
    var moveCount: String { staticTexts["moveCount"].label }
    var wallet: XCUIElement { buttons.matching(identifier: "pointsBalance").firstMatch }
    var perfectCount: XCUIElement { descendants(matching: .any).matching(identifier: "perfectMoveCount").firstMatch }
    var settingsDone: XCUIElement { navigationBars["Settings"].buttons["Done"] }

    func relaunch(arguments: [String] = ["--no-ads"]) {
        terminate()
        launchArguments = arguments
        launch()
    }

    func restoreGame() {
        relaunch()
        XCTAssertTrue(mazeBoard.waitForExistence(timeout: 15))
    }

    func scrollTo(_ element: XCUIElement, maxSwipes: Int, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<maxSwipes where !element.isHittable { swipeUp() }
        XCTAssertTrue(element.isHittable, file: file, line: line)
    }

    func requestHint() throws -> Swipe {
        buttons["reward_hint"].tap()
        return try Swipe(hint: staticTexts["playInstructions"].label)
    }

    func moveWithHint() throws {
        try requestHint().perform(on: mazeBoard)
    }

    func backtrack(_ opening: Swipe) throws {
        opening.perform(on: mazeBoard)
        let firstStop = try XCTUnwrap(mazeBoard.value as? String)
        opening.reverse.perform(on: mazeBoard)
        opening.perform(on: mazeBoard)
        XCTAssertEqual(mazeBoard.value as? String, firstStop, "The extra two moves return to identical position and paint")
        XCTAssertEqual(moveCount, "3 moves")
    }

    private var completedMaze: Bool {
        if otherElements["perfectSolveAward"].exists { return true }
        guard mazeBoard.exists, let value = mazeBoard.value as? String else { return false }
        let counts = value.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init)
        return counts.count == 4 && counts[2] == counts[3]
    }

    /// Recheck after the hint tap so an automatic advance can't send a swipe to the next board.
    @discardableResult
    func solveMaze(waitForAdvance: Bool = true, velocity: XCUIGestureVelocity = .fast) throws -> Int {
        let title = levelTitle.label
        func completed() -> Bool {
            let finished = waitForAdvance ? waitForMazeAdvanceAfterCompletion(from: title) : completedMaze
            return finished || levelTitle.label != title
        }

        for moves in 0..<80 {
            if completed() { return moves }
            XCTAssertFalse(buttons["Keep rolling"].exists)
            buttons["reward_hint"].tap()
            if completed() { return moves }
            try Swipe(hint: staticTexts["playInstructions"].label).perform(on: mazeBoard, velocity: velocity)
        }
        XCTAssertTrue(completed(), "Maze did not finish in 80 hinted moves")
        return 80
    }

    /// A solved board can briefly hide its controls while the award is visible.
    func waitForMazeAdvanceAfterCompletion(from title: String) -> Bool {
        guard completedMaze else { return false }
        let nextLevel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.levelTitle.exists && self.levelTitle.label != title
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nextLevel], timeout: 8), .completed)
        return true
    }
}
