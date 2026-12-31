#if canImport(GoogleMobileAds)
import Combine
import GoogleMobileAds
import MarketplaceKit
import StoreKit
import XCTest
@testable import PrismRoll

@MainActor
final class AdPrivacyTests: XCTestCase {
    func testOnlyConfirmedAppStoreDistributionAllowsProductionAds() throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("AppDistributor requires iOS 17.4") }
        XCTAssertEqual(AdConfiguration.distribution(from: .appStore), .appStore)
        XCTAssertEqual(AdConfiguration.distribution(from: .testFlight), .testFlight)
        XCTAssertEqual(AdConfiguration.distribution(from: .other), .unknown)
        XCTAssertEqual(AdConfiguration.distribution(from: nil), .unknown)
    }

    func testLegacyStoreKitDistribution() {
        XCTAssertEqual(AdConfiguration.distribution(environment: .production), .appStore)
        XCTAssertEqual(AdConfiguration.distribution(environment: .sandbox), .testFlight)
        XCTAssertEqual(AdConfiguration.distribution(environment: .xcode), .unknown)
    }

    func testAdFreshnessUsesTheLoadClock() {
        let start = Date()
        let inventory = AdInventory.ready("test", loadedAt: start)
        XCTAssertNil(inventory.ad(at: start.addingTimeInterval(-1)))
        XCTAssertEqual(inventory.ad(at: start.addingTimeInterval(3299)), "test")
        XCTAssertNil(inventory.ad(at: start.addingTimeInterval(3300)))
    }

    func testUnknownDistributionCannotGrantInstantRewards() async {
        var now = Date()
        var checks = 0
        let ads = AdService(configuration: nil, now: { now }, checkDistribution: {
            checks += 1
            return checks == 1 ? .unknown : .testFlight
        })
        await waitForCompletion(ads.$privacyActivity, .refreshing, action: ads.prepare)
        XCTAssertFalse(ads.allowsAdvertising)
        XCTAssertFalse(ads.canOfferReward)
        var dismissed = 0
        ads.requestReward(onReward: { _ in XCTFail("No beta or verified video") }, onDismiss: { dismissed += 1 })
        XCTAssertEqual(dismissed, 1)
        ads.prepare()
        XCTAssertFalse(ads.isUpdatingConsent)
        now.addTimeInterval(30)
        await waitForCompletion(ads.$privacyActivity, .refreshing, action: ads.prepare)
        XCTAssertTrue(ads.instantRewards)
        XCTAssertEqual(checks, 2)
    }

    func testBetaInstallSkipsConsentAndBothAdFormatsEvenAfterEntitlementChanges() async {
        let privacy = AdPrivacy(
            refresh: { XCTFail("TestFlight should never request consent") },
            currentForm: { XCTFail("TestFlight should never query ad privacy"); return nil },
            present: { _ in XCTFail("TestFlight should never present a consent form") },
            canRequestAds: { XCTFail("TestFlight should never check ad permissions"); return false }
        )
        var checks = 0
        let ads = AdService(configuration: AdConfiguration(rewardedUnitID: "test", interstitialUnitID: "test"),
                            privacy: privacy, checkDistribution: { checks += 1; return .testFlight })
        var continued = 0
        await waitForCompletion(ads.$privacyActivity, .refreshing) {
            ads.prepare()
            ads.prepare()
            XCTAssertFalse(ads.allowsAdvertising)
            XCTAssertFalse(ads.canOfferReward)
            ads.presentInterstitial { continued += 1 }
            XCTAssertEqual(continued, 1)
        }
        ads.interstitialsDisabled = true
        ads.interstitialsDisabled = false
        ads.prepare()
        ads.presentPrivacyOptions()
        ads.presentInterstitial { continued += 1 }
        ads.presentRewarded(onReward: { XCTFail("No video was watched") }, onDismiss: { continued += 1 })
        XCTAssertEqual(continued, 3)
        XCTAssertEqual(checks, 1)
        XCTAssertFalse(ads.allowsAdvertising)
        XCTAssertFalse(ads.isUpdatingConsent)
        XCTAssertNil(ads.privacyForm)
        XCTAssertFalse(ads.isPresenting)
        XCTAssertFalse(ads.canShowRewarded)
        XCTAssertTrue(ads.canOfferReward)
        for placement in [AdService.RewardedPlacement.gameplay, .completionBonus, .coinShop] {
            var callbacks = [String]()
            ads.requestReward(placement: placement, onReward: { callbacks.append($0.rawValue) },
                              onDismiss: { callbacks.append("dismiss") })
            XCTAssertEqual(callbacks, ["testflight", "dismiss"])
            XCTAssertFalse(ads.isPresenting)
        }
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
    }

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
                            privacy: privacy, checkDistribution: { .appStore })
        await waitForCompletion(ads.$privacyActivity, .refreshing, action: ads.prepare)
        XCTAssertTrue(ads.allowsAdvertising)
        XCTAssertFalse(ads.canOfferReward)
        XCTAssertEqual(ads.privacyForm, .consent)
        XCTAssertFalse(ads.isPrivacyFormPresenting)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
        var continued = 0
        ads.prepare()
        ads.presentInterstitial { continued += 1 }
        ads.requestReward(onReward: { _ in XCTFail("No reward without a video") }, onDismiss: { continued += 1 })
        XCTAssertEqual(continued, 2)
        XCTAssertEqual(refreshes, 1)
        XCTAssertTrue(presentations.isEmpty)

        await waitForCompletion(ads.$privacyActivity, .presenting, action: ads.presentPrivacyOptions)
        XCTAssertEqual(presentations, [.consent])
        XCTAssertEqual(ads.privacyForm, .options)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
        await waitForCompletion(ads.$privacyActivity, .presenting, action: ads.presentPrivacyOptions)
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
                            privacy: privacy, checkDistribution: { .appStore })
        await waitForCompletion(ads.$privacyActivity, .refreshing, action: ads.prepare)
        XCTAssertNil(ads.privacyForm)
        XCTAssertFalse(ads.isPrivacyFormPresenting)
        XCTAssertEqual(ads.rewardedAvailability, .unavailable)
    }

    private func waitForCompletion(_ activity: Published<AdPrivacy.Activity?>.Publisher, _ expected: AdPrivacy.Activity,
                                   action: () -> Void) async {
        let finished = expectation(description: "Privacy action finished")
        let observer = activity.drop(while: { $0 != expected }).first(where: { $0 == nil }).sink { _ in finished.fulfill() }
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
