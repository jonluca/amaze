#if canImport(UIKit)
import GoogleMobileAds
import XCTest
@testable import PrismRoll

@MainActor
final class AnalyticsServiceTests: XCTestCase {
    func testFirstLaunchStartsUsageAnalyticsByDefault() throws {
        let (service, transport) = try makeFixture()

        XCTAssertTrue(service.isEnabled)
        XCTAssertTrue(service.isAvailable)
        XCTAssertTrue(transport.actions.isEmpty)
        service.configure()
        service.record("level_start", parameters: ["level": .count(1)])

        XCTAssertEqual(transport.actions, [.configure, .consent(true), .collection(true)])
        XCTAssertEqual(transport.events.map(\.name), ["level_start"])
    }

    func testOptInStartsAnalyticsOnceAndRecordsStructuredEvents() throws {
        let defaults = try makeGameDefaults()
        defaults.set(false, forKey: AnalyticsService.consentDefaultsKey)
        let transport = RecordingAnalyticsTransport()
        let service = transport.makeService(defaults)
        service.configure()
        XCTAssertTrue(transport.actions.isEmpty)
        service.setEnabled(true)
        service.configure()
        service.setEnabled(true)
        service.record("level_start", parameters: ["level": .count(2), "mode": .text("classic")])
        service.screen("collection")

        XCTAssertEqual(transport.actions, [.configure, .consent(true), .collection(true)])
        XCTAssertEqual(transport.events.map(\.name), ["level_start", "screen_view"])
        XCTAssertEqual(transport.events[0].parameters["level"] as? Int, 2)
        XCTAssertEqual(transport.events[0].parameters["mode"] as? String, "classic")
        XCTAssertEqual(transport.events[1].parameters["screen_name"] as? String, "collection")
        XCTAssertEqual(transport.events[1].parameters["screen_class"] as? String, "PrismRoll")
    }

    func testStoredChoiceSurvivesServiceRecreationAndGameSaveRemoval() throws {
        let defaults = try makeGameDefaults()
        let first = RecordingAnalyticsTransport().makeService(defaults)
        first.setEnabled(true)
        for key in ["prism.snapshot.v2", "prism.progress", "prism.runs", "prism.mode"] {
            defaults.set("fixture", forKey: key)
            defaults.removeObject(forKey: key)
        }

        let transport = RecordingAnalyticsTransport()
        let restored = transport.makeService(defaults)
        XCTAssertEqual(defaults.object(forKey: AnalyticsService.consentDefaultsKey) as? Bool, true)
        XCTAssertTrue(restored.isEnabled)
        XCTAssertTrue(transport.actions.isEmpty)
        restored.configure()
        XCTAssertEqual(transport.actions, [.configure, .consent(true), .collection(true)])

        restored.setEnabled(false)
        XCTAssertEqual(defaults.object(forKey: AnalyticsService.consentDefaultsKey) as? Bool, false)
        let declinedTransport = RecordingAnalyticsTransport()
        let declined = declinedTransport.makeService(defaults)
        declined.configure()
        declined.screen("home")
        XCTAssertFalse(declined.isEnabled)
        XCTAssertTrue(declinedTransport.actions.isEmpty)
        XCTAssertTrue(declinedTransport.events.isEmpty)
    }

    func testRevokingConsentStopsCollectionBeforeResetAndDropsSubsequentEvents() throws {
        let (service, transport) = try makeFixture()
        service.configure()
        service.record("level_start")
        service.setEnabled(false)
        service.record("level_end")
        service.setEnabled(false)

        XCTAssertEqual(transport.actions, [
            .configure, .consent(true), .collection(true),
            .collection(false), .consent(false), .reset, .consent(false)
        ])
        XCTAssertEqual(transport.events.map(\.name), ["level_start"])

        service.setEnabled(true)
        service.record("level_end")
        XCTAssertEqual(transport.actions.suffix(2), [.consent(true), .collection(true)])
        XCTAssertEqual(transport.actions.filter { $0 == .configure }.count, 1)
        XCTAssertEqual(transport.events.map(\.name), ["level_start", "level_end"])
    }

    func testUnavailableOrInvalidConfigurationNeverRecords() throws {
        let defaults = try makeGameDefaults()
        let unavailable = RecordingAnalyticsTransport()
        unavailable.isAvailable = false
        let service = unavailable.makeService(defaults)
        service.setEnabled(true)
        service.record("level_start")
        XCTAssertFalse(service.isAvailable)
        XCTAssertTrue(unavailable.actions.isEmpty)
        XCTAssertTrue(unavailable.events.isEmpty)

        let invalid = RecordingAnalyticsTransport()
        invalid.configureSucceeds = false
        let invalidService = invalid.makeService(defaults)
        invalidService.configure()
        invalidService.record("level_start")
        XCTAssertFalse(invalidService.isAvailable)
        XCTAssertEqual(invalid.actions, [.configure])
        XCTAssertTrue(invalid.events.isEmpty)
    }

    func testDebugBuildNeedsExplicitAnalyticsDebugFlag() throws {
        let suppressed = AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: true)
        XCTAssertFalse(suppressed.allowsCollection)
        try assertSuppressed(suppressed)

        let enabled = AnalyticsRuntime(arguments: ["--analytics-debug"], environment: [:], isDebugBuild: true)
        XCTAssertTrue(enabled.allowsCollection)
        let defaults = try makeGameDefaults()
        let transport = RecordingAnalyticsTransport()
        let service = AnalyticsService(defaults: defaults, transport: transport, runtime: enabled)
        service.setEnabled(true)
        service.record("level_start")
        XCTAssertEqual(transport.events.count, 1)
    }

    func testUITestsAndXCTestAlwaysSuppressIncludingInReleaseAndWithDebugFlag() throws {
        let runtimes = [
            AnalyticsRuntime(arguments: ["--uitesting", "--analytics-debug"], environment: [:], isDebugBuild: true),
            AnalyticsRuntime(arguments: ["--uitesting"], environment: [:], isDebugBuild: false),
            AnalyticsRuntime(arguments: ["--analytics-debug"], environment: ["XCTestConfigurationFilePath": "/test"], isDebugBuild: true),
            AnalyticsRuntime(arguments: [], environment: ["XCTestBundlePath": "/test"], isDebugBuild: false),
            AnalyticsRuntime(arguments: ["--analytics-debug"], environment: [:], isDebugBuild: false, isRunningTests: true)
        ]
        for runtime in runtimes {
            XCTAssertFalse(runtime.allowsCollection)
            try assertSuppressed(runtime)
        }
    }

    func testPaidCallbacksMapSDKAmountsWithoutStandardRevenueEventsOrIdentifiers() async throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(false)
        let ads = AdService(configuration: nil, analytics: service)
        let rewarded = ads.makePaidEventHandler(.rewarded)
        let interstitial = ads.makePaidEventHandler(.interstitial)
        // Loading while opted out does not suppress a future, newly consented receipt.
        service.setEnabled(true)
        rewarded(PaidValue(amount: "0.005", currency: "USD", precision: .estimated))
        interstitial(PaidValue(amount: "0.12", currency: "EUR", precision: .precise))
        await drainPaidCallbacks()

        XCTAssertEqual(transport.events.map(\.name), ["ad_revenue_paid", "ad_revenue_paid"])
        XCTAssertEqual(transport.events[0].parameters["ad_value"] as? Double, 0.005)
        XCTAssertEqual(transport.events[1].parameters["ad_value"] as? Double, 0.12)
        XCTAssertEqual(transport.events.compactMap { $0.parameters["ad_currency"] as? String }, ["USD", "EUR"])
        XCTAssertEqual(transport.events.compactMap { $0.parameters["ad_format"] as? String }, ["rewarded", "interstitial"])
        XCTAssertEqual(transport.events.compactMap { $0.parameters["ad_value_precision"] as? Int }, [1, 3])
        XCTAssertTrue(transport.events.allSatisfy {
            Set($0.parameters.keys) == ["ad_value", "ad_currency", "ad_value_precision", "ad_format"]
        })
        XCTAssertTrue(transport.transactions.isEmpty)
    }

    func testPaidCallbackConsumesOnlyItsOwnSingleUseAdIncludingRepeatedValues() async throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(true)
        let ads = AdService(configuration: nil, analytics: service)
        let first = ads.makePaidEventHandler(.rewarded)
        let second = ads.makePaidEventHandler(.rewarded)
        let value = PaidValue(amount: "0.005", currency: "USD", precision: .publisherProvided)
        first(value)
        first(value)
        first(PaidValue(amount: "0.009", currency: "USD", precision: .precise))
        second(value)
        await drainPaidCallbacks()

        XCTAssertEqual(transport.events.map(\.name), ["ad_revenue_paid", "ad_revenue_paid"])
        XCTAssertEqual(transport.events.compactMap { $0.parameters["ad_value"] as? Double }, [0.005, 0.005])
        XCTAssertEqual(transport.events.compactMap { $0.parameters["ad_value_precision"] as? Int }, [2, 2])
    }

    func testPaidCallbackFromBackgroundQueueRecordsOnAnalyticsOwner() async throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(true)
        let callback = AdService(configuration: nil, analytics: service).makePaidEventHandler(.interstitial)
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                callback(PaidValue(amount: "0.025", currency: "USD", precision: .estimated))
                continuation.resume()
            }
        }
        await drainPaidCallbacks()
        XCTAssertEqual(transport.events.map(\.name), ["ad_revenue_paid"])
        XCTAssertEqual(transport.events.first?.parameters["ad_value"] as? Double, 0.025)
    }

    func testPaidCallbacksRespectConsentAndNeverReplaySuppressedReceipts() async throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(false)
        let ads = AdService(configuration: nil, analytics: service)
        let beforeConsent = ads.makePaidEventHandler(.rewarded)
        let value = PaidValue(amount: "0.005", currency: "USD", precision: .estimated)
        beforeConsent(value)
        await drainPaidCallbacks()
        XCTAssertTrue(transport.actions.isEmpty)
        service.setEnabled(true)
        beforeConsent(value)
        let consented = ads.makePaidEventHandler(.interstitial)
        consented(value)
        await drainPaidCallbacks()
        XCTAssertEqual(transport.events.count, 1)

        service.setEnabled(false)
        let revoked = ads.makePaidEventHandler(.rewarded)
        revoked(value)
        await drainPaidCallbacks()
        service.setEnabled(true)
        revoked(value)
        await drainPaidCallbacks()
        XCTAssertEqual(transport.events.count, 1)
    }

    func testQueuedPaidReceiptsCannotCrossAnOptInOrRevocationBoundary() async throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(false)
        let ads = AdService(configuration: nil, analytics: service)
        let value = PaidValue(amount: "0.005", currency: "USD", precision: .estimated)
        let beforeConsent = ads.makePaidEventHandler(.rewarded)
        beforeConsent(value)
        service.setEnabled(true)
        await drainPaidCallbacks()
        XCTAssertTrue(transport.events.isEmpty)

        service.setEnabled(false)
        service.setEnabled(true)
        let beforeRevocation = ads.makePaidEventHandler(.interstitial)
        beforeRevocation(value)
        service.setEnabled(false)
        service.setEnabled(true)
        await drainPaidCallbacks()
        XCTAssertTrue(transport.events.isEmpty)
    }

    func testAdRevenueRejectsInvalidValuesButPreservesSDKZeroUnknownPrecision() throws {
        let (service, transport) = try makeFixture()
        service.setEnabled(true)
        for value in [-1, Double.nan, Double.infinity] {
            service.recordAdRevenue(value: value, currency: "USD", precision: 3, format: .rewarded, occurredAt: .now)
        }
        for currency in ["", "usd", "US", "USDD", "€€€"] {
            service.recordAdRevenue(value: 1, currency: currency, precision: 3, format: .rewarded, occurredAt: .now)
        }
        XCTAssertNil(PaidAdFormat(rawValue: "arbitrary"))
        service.recordAdRevenue(value: 0, currency: "USD", precision: 0, format: .rewarded, occurredAt: .now)
        XCTAssertEqual(transport.events.map(\.name), ["ad_revenue_paid"])
        XCTAssertEqual(transport.events[0].parameters["ad_value"] as? Double, 0)
        XCTAssertEqual(transport.events[0].parameters["ad_value_precision"] as? Int, 0)
    }

    private func makeFixture() throws -> (AnalyticsService, RecordingAnalyticsTransport) {
        let transport = RecordingAnalyticsTransport()
        return (transport.makeService(try makeGameDefaults()), transport)
    }

    private func assertSuppressed(_ runtime: AnalyticsRuntime) throws {
        let defaults = try makeGameDefaults()
        let transport = RecordingAnalyticsTransport()
        let service = AnalyticsService(defaults: defaults, transport: transport, runtime: runtime)
        XCTAssertTrue(service.isEnabled)
        service.configure()
        service.record("level_start")
        service.setEnabled(false)
        service.setEnabled(true)
        service.screen("home")
        service.recordAdRevenue(value: 0.005, currency: "USD", precision: 1, format: .rewarded, occurredAt: .now)
        XCTAssertTrue(transport.actions.isEmpty)
        XCTAssertTrue(transport.events.isEmpty)
    }

    private func drainPaidCallbacks() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private final class PaidValue: AdValue {
        private let amount: NSDecimalNumber
        private let currency: String
        private let reportedPrecision: AdValuePrecision
        override var value: NSDecimalNumber { amount }
        override var currencyCode: String { currency }
        override var precision: AdValuePrecision { reportedPrecision }

        init(amount: String, currency: String, precision: AdValuePrecision) {
            self.amount = NSDecimalNumber(string: amount)
            self.currency = currency
            reportedPrecision = precision
            super.init()
        }
    }
}
#endif
