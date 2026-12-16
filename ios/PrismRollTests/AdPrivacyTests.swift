#if canImport(GoogleMobileAds)
import Combine
import GoogleMobileAds
import XCTest
@testable import PrismRoll

@MainActor
final class AdPrivacyTests: XCTestCase {
    func testRequiredConsentWaitsForSettingsAndNeverInterruptsPlay() async {
        var form: AdPrivacy.Form? = .consent
        var presentations: [AdPrivacy.Form] = []
        var refreshes = 0
        let privacy = AdPrivacy(
            refresh: { refreshes += 1 },
            currentForm: { form },
            present: { presented in
                presentations.append(presented)
                form = .options
            },
            canRequestAds: { false }
        )
        let ads = AdService(configuration: AdConfiguration(rewardedUnitID: "test", interstitialUnitID: "test"),
                            privacy: privacy)
        await waitForCompletion(ads.$isUpdatingConsent, action: ads.prepare)
        XCTAssertEqual(ads.privacyForm, .consent)
        XCTAssertFalse(ads.isPrivacyFormPresenting)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
        var continued = 0
        ads.prepare()
        ads.presentInterstitial { continued += 1 }
        ads.presentRewarded(onReward: { XCTFail("No reward without a video") }, onDismiss: { continued += 1 })
        XCTAssertEqual(continued, 2)
        XCTAssertEqual(refreshes, 1)
        XCTAssertTrue(presentations.isEmpty)

        await waitForCompletion(ads.$isPrivacyFormPresenting, action: ads.presentPrivacyOptions)
        XCTAssertEqual(presentations, [.consent])
        XCTAssertEqual(ads.privacyForm, .options)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
        await waitForCompletion(ads.$isPrivacyFormPresenting, action: ads.presentPrivacyOptions)
        XCTAssertEqual(presentations, [.consent, .options])
    }

    func testFailedConsentRefreshDoesNotOpenAFormOrEnableAds() async {
        let privacy = AdPrivacy(
            refresh: { throw URLError(.notConnectedToInternet) },
            currentForm: { nil },
            present: { _ in XCTFail("No privacy form is available") },
            canRequestAds: { false }
        )
        let ads = AdService(configuration: AdConfiguration(rewardedUnitID: "test", interstitialUnitID: "test"),
                            privacy: privacy)
        await waitForCompletion(ads.$isUpdatingConsent, action: ads.prepare)
        XCTAssertNil(ads.privacyForm)
        XCTAssertFalse(ads.isPrivacyFormPresenting)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
    }

    private func waitForCompletion(_ busy: Published<Bool>.Publisher, action: () -> Void) async {
        let finished = expectation(description: "Privacy action finished")
        let observer = busy.dropFirst().first(where: { !$0 }).sink { _ in finished.fulfill() }
        defer { observer.cancel() }
        action()
        await fulfillment(of: [finished], timeout: 3)
    }

    func testSoundPreferenceUpdatesSDKBeforeAdPreparation() async {
        let previousMuted = MobileAds.shared.isApplicationMuted
        let ads = AdService(configuration: nil)

        func expectMuted(_ expected: Bool) async {
            let applied = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "applicationMuted == %@", NSNumber(value: expected)),
                object: MobileAds.shared
            )
            await fulfillment(of: [applied], timeout: 3)
        }

        ads.setSoundEnabled(false)
        await expectMuted(true)

        ads.prepare()
        XCTAssertTrue(MobileAds.shared.isApplicationMuted,
                      "Preparing unavailable ads must preserve the app's sound preference")

        ads.setSoundEnabled(true)
        await expectMuted(false)

        MobileAds.shared.isApplicationMuted = previousMuted
        await expectMuted(previousMuted)
    }

    func testNonPersonalizedSignalSurvivesSDKRequestCopy() throws {
        let request = AdConfiguration.makeRequest()
        let copied = try XCTUnwrap(request.copy() as? Request)
        let extras = try XCTUnwrap(copied.adNetworkExtras(for: Extras.self) as? Extras)
        XCTAssertEqual(extras.additionalParameters?["npa"] as? String, "1")
        XCTAssertNil(copied.contentURL)
        XCTAssertNil(copied.keywords)
    }
}
#endif
