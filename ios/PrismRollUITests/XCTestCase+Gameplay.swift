import XCTest

@MainActor
extension XCTestCase {
    var englishLocale: [String] { ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] }

    var largestText: [String] { ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }

    func launchGame(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"] + extra
        app.launch()
        XCTAssertTrue(app.mazeBoard.waitForExistence(timeout: 15))
        return app
    }

    func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func remainingSeconds(_ app: XCUIApplication) -> Int {
        let text = app.staticTexts["timeRemaining"].label
        let parts = text.split(separator: ":")
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]) else {
            XCTFail("Unexpected timer text: \(text)")
            return 0
        }
        return minutes * 60 + seconds
    }

    /// Sheets can hide the clock from accessibility. Check the budget on each side.
    func assertTimerPauses(in app: XCUIApplication, opening button: XCUIElement, closing done: XCUIElement,
                           screenshot: String, file: StaticString = #filePath, line: UInt = #line) {
        let paint = app.mazeBoard.value as? String
        let stage = app.staticTexts["timeRushStage"].label
        let before = remainingSeconds(app)
        button.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 3), file: file, line: line)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !done.exists }, object: nil)
        dismissed.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 2), .completed, file: file, line: line)
        capture(app, screenshot)
        done.tap()
        let after = remainingSeconds(app)
        XCTAssertGreaterThanOrEqual(after, before - 1, "Allow one second for modal gestures", file: file, line: line)
        XCTAssertLessThanOrEqual(after, before, file: file, line: line)
        XCTAssertEqual(app.moveCount, "1 move", file: file, line: line)
        XCTAssertEqual(app.staticTexts["timeRushStage"].label, stage, file: file, line: line)
        XCTAssertEqual(app.mazeBoard.value as? String, paint, file: file, line: line)
        assertClockResumes(app, from: String(format: "%02d:%02d", after / 60, after % 60), file: file, line: line)
    }

    func assertClockResumes(_ app: XCUIApplication, from value: String, file: StaticString = #filePath, line: UInt = #line) {
        let resumed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", value),
                                                object: app.staticTexts["timeRemaining"])
        XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 3), .completed, file: file, line: line)
    }
}
