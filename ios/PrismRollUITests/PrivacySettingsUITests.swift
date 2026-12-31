import XCTest

@MainActor
final class PrivacySettingsUITests: XCTestCase {
    func testInstantRewardsAndAdFreeSettingsInTestFlight() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let testFlight = ["--simulate-testflight"] + englishLocale
        app.launchArguments = testFlight + ["--uitesting", "--ui-test-level", "6"]
        app.launchEnvironment["PRISM_GAME_CENTER_STATE"] = "offline"
        app.launch()
        let wallet = app.buttons["pointsBalance"]
        XCTAssertTrue(wallet.waitForExistence(timeout: 15))
        XCTAssertEqual(wallet.label, "0 coins")
        wallet.tap()
        let claim = app.buttons["claimTestFlightCoins"]
        XCTAssertTrue(claim.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["watchCoinAd"].exists)
        XCTAssertFalse(app.buttons["retryCoinAd"].exists)
        XCTAssertFalse(app.staticTexts["Earn 50 coins per completed video."].exists)
        let balance = app.descendants(matching: .any).matching(identifier: "coinShopBalance").firstMatch
        for expected in ["50 coins", "100 coins"] {
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: claim)
            waitForExpectations(timeout: 10)
            claim.tap()
            XCTAssertEqual(balance.label, expected)
        }
        app.buttons["coinShopDone"].tap()

        // Relaunch with normal ad configuration and without the UI test hint shortcut.
        app.relaunch(arguments: testFlight)
        XCTAssertTrue(wallet.waitForExistence(timeout: 15))
        XCTAssertEqual(wallet.label, "100 coins")
        XCTAssertEqual(app.levelTitle.label, "Level 6")
        func tapReward(_ identifier: String) {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertFalse(button.label.localizedCaseInsensitiveContains("Watch ad"))
            button.tap()
        }
        tapReward("reward_hint")
        expectation(for: NSPredicate(format: "label MATCHES %@", "Swipe (up|down|left|right)"),
                    evaluatedWith: app.staticTexts["playInstructions"])
        waitForExpectations(timeout: 5)
        tapReward("reward_skip")
        XCTAssertEqual(app.levelTitle.label, "Level 7")
        XCTAssertEqual(wallet.label, "100 coins")

        // Before the first swipe, the clock is stationary.
        let modes = app.modePicker
        modes.buttons["Time Rush"].tap()
        let clock = app.staticTexts["timeRemaining"]
        let extended = remainingSeconds(app) + 30
        tapReward("reward_extraTime")
        XCTAssertEqual(clock.label, String(format: "%02d:%02d", extended / 60, extended % 60))

        modes.buttons["Limited Moves"].tap()
        let moves = app.otherElements["movesRemaining"]
        let initial = try XCTUnwrap(moves.label.split(separator: " ").first.flatMap { Int($0) })
        tapReward("reward_extraMoves")
        XCTAssertEqual(moves.label, "\(initial + 3) moves left")

        openPrivacySettings(app)
        XCTAssertFalse(app.buttons["purchaseNoAds"].exists)
        XCTAssertFalse(app.staticTexts["purchaseStatus"].exists)
        XCTAssertFalse(app.buttons["restorePurchases"].exists)
        XCTAssertFalse(app.buttons["manageAdPrivacy"].exists)
    }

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

        // Resetting game progress must leave the privacy settings intact.
        app.relaunch(arguments: ["--uitesting"])
        openPrivacySettings(app)
        XCTAssertEqual(analytics.value as? String, "0")
        capture(app, "Independent sharing settings")
        if hasAttribution {
            reveal(attribution, in: app, scrollingUp: true)
            XCTAssertEqual(attribution.value as? String, "0")
        }
    }

    private func openPrivacySettings(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        reveal(app.switches["analyticsToggle"], in: app, scrollingUp: true)
        XCTAssertFalse(app.switches["Share saved and future crash reports"].exists)
    }

    private func reveal(_ toggle: XCUIElement, in app: XCUIApplication, scrollingUp: Bool) {
        for _ in 0..<8 where !toggle.exists || !toggle.isHittable {
            if scrollingUp { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(toggle.exists && toggle.isHittable)
    }

    private func set(_ toggle: XCUIElement, enabled: Bool) {
        if (toggle.value as? String == "1") != enabled {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, enabled ? "1" : "0")
    }
}
