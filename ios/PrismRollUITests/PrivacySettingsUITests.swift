import XCTest

final class PrivacySettingsUITests: XCTestCase {
    @MainActor
    func testAnalyticsAndAttributionOptOutsPersistAcrossLaunches() {
        let app = XCUIApplication()
        // Exercise the normal launch path. The old usage prompt skipped --uitesting.
        app.launchArguments = ["--no-ads"]
        app.launch()
        openPrivacySettings(app)
        let analytics = app.switches["analyticsToggle"]
        let attribution = app.switches["attributionToggle"]
        set(analytics, enabled: true)
        // Keyless builds omit the AppsFlyer control.
        let hasAttribution = attribution.exists
        if hasAttribution {
            reveal(attribution, in: app, scrollingUp: true)
            set(attribution, enabled: true)
            set(attribution, enabled: false)
            reveal(analytics, in: app, scrollingUp: false)
            XCTAssertEqual(analytics.value as? String, "1")
        }
        set(analytics, enabled: false)
        app.terminate()

        // Resetting game progress must leave the privacy settings intact.
        app.launchArguments = ["--uitesting"]
        app.launch()
        openPrivacySettings(app)
        XCTAssertEqual(analytics.value as? String, "0")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Independent sharing settings"
        attachment.lifetime = .keepAlways
        add(attachment)
        if hasAttribution {
            reveal(attribution, in: app, scrollingUp: true)
            XCTAssertEqual(attribution.value as? String, "0")
        }
    }

    @MainActor
    private func openPrivacySettings(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        reveal(app.switches["analyticsToggle"], in: app, scrollingUp: true)
        XCTAssertFalse(app.switches["Share saved and future crash reports"].exists)
    }

    @MainActor
    private func reveal(_ toggle: XCUIElement, in app: XCUIApplication, scrollingUp: Bool) {
        for _ in 0..<8 where !toggle.exists || !toggle.isHittable {
            if scrollingUp { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(toggle.exists && toggle.isHittable)
    }

    @MainActor
    private func set(_ toggle: XCUIElement, enabled: Bool) {
        if (toggle.value as? String == "1") != enabled {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, enabled ? "1" : "0")
    }
}
