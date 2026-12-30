import XCTest

extension XCUIApplication {
    @MainActor
    var mazeIsFullyPainted: Bool {
        let board = otherElements["mazeBoard"]
        guard board.exists, let value = board.value as? String else { return false }
        let counts = value.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init)
        return counts.count == 4 && counts[2] == counts[3]
    }

    /// Recheck after the hint tap so an automatic advance can't send a swipe to the next board.
    @MainActor
    @discardableResult
    func solveMaze(waitForAdvance: Bool = true, velocity: XCUIGestureVelocity = .fast) -> Int {
        let heading = staticTexts["levelTitle"]
        let title = heading.label
        func completed() -> Bool {
            if waitForAdvance { return waitForMazeAdvanceAfterCompletion(from: title) || heading.label != title }
            return otherElements["perfectSolveAward"].exists || mazeIsFullyPainted || heading.label != title
        }

        for moves in 0..<80 {
            if completed() { return moves }
            XCTAssertFalse(buttons["Keep rolling"].exists)
            buttons["reward_hint"].tap()
            if completed() { return moves }
            guard otherElements["mazeBoard"].followHint(staticTexts["playInstructions"].label, velocity: velocity) else { return moves }
        }
        XCTAssertTrue(completed(), "Maze did not finish in 80 hinted moves")
        return 80
    }

    /// A solved board can briefly hide its controls while the award is visible.
    @MainActor
    @discardableResult
    func waitForMazeAdvanceAfterCompletion(from title: String) -> Bool {
        guard otherElements["perfectSolveAward"].exists || mazeIsFullyPainted else { return false }
        let nextLevel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let heading = self.staticTexts["levelTitle"]
            return heading.exists && heading.label != title
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nextLevel], timeout: 8), .completed)
        return true
    }
}

extension XCUIElement {
    @MainActor
    @discardableResult
    func followHint(_ instruction: String, velocity: XCUIGestureVelocity = .fast) -> Bool {
        switch instruction {
        case "Swipe up": swipeUp(velocity: velocity)
        case "Swipe down": swipeDown(velocity: velocity)
        case "Swipe left": swipeLeft(velocity: velocity)
        case "Swipe right": swipeRight(velocity: velocity)
        default: XCTFail("Missing hint: \(instruction)"); return false
        }
        return true
    }
}
