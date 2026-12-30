import XCTest

@MainActor
extension XCTestCase {
    var englishLocale: [String] { ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] }

    func launchGame(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"] + extra
        app.launch()
        XCTAssertTrue(app.otherElements["mazeBoard"].waitForExistence(timeout: 15))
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

    func reverseHint(_ hint: String) -> String {
        switch hint {
        case "Swipe up": return "Swipe down"
        case "Swipe down": return "Swipe up"
        case "Swipe left": return "Swipe right"
        case "Swipe right": return "Swipe left"
        default: XCTFail("Missing hint: \(hint)"); return ""
        }
    }
}
