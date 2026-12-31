#if canImport(UIKit)
import XCTest
@testable import PrismRoll

@MainActor
final class AppsFlyerAttributionTests: XCTestCase {
    func testMissingOrTemplateKeyCannotEnableSDK() throws {
        for key in [nil, "", "   ", "$(APPSFLYER_DEV_KEY)", "<YOUR_DEV_KEY>", "placeholder", "YOUR_DEV_KEY"] {
            let config = AppsFlyerConfiguration(developerKey: key)
            XCTAssertNil(config)
            let recorder = RecordingInstallAttributionTransport()
            let service = try makeService(recorder, configuration: config)
            service.setEnabled(true)
            service.setUsageAnalyticsEnabled(true)
            XCTAssertFalse(service.isAvailable)
            XCTAssertTrue(recorder.actions.isEmpty)
        }
    }

    func testUsageOptOutBlocksDefaultAttributionUntilUsageIsReenabled() throws {
        let defaults = try makeGameDefaults()
        defaults.set(false, forKey: AnalyticsService.consentDefaultsKey)
        let recorder = RecordingInstallAttributionTransport()
        let attribution = try makeService(recorder, defaults: defaults)
        let analytics = RecordingAnalyticsTransport().makeService(defaults, attribution: attribution)
        analytics.configure()
        XCTAssertTrue(attribution.isEnabled)
        XCTAssertTrue(recorder.actions.isEmpty)
        analytics.setEnabled(true)
        recorder.signalReady()
        XCTAssertEqual(recorder.actions, ["initialize", "start"])
        XCTAssertNil(defaults.object(forKey: AppsFlyerAttributionService.consentDefaultsKey))
    }

    func testSavedAttributionOptOutRequiresReenablingAndActiveUsageAnalyticsInEitherOrder() throws {
        for attributionFirst in [false, true] {
            let defaults = try makeGameDefaults()
            defaults.set(false, forKey: AppsFlyerAttributionService.consentDefaultsKey)
            let recorder = RecordingInstallAttributionTransport()
            let service = try makeService(recorder, defaults: defaults)
            XCTAssertFalse(service.isEnabled)
            if attributionFirst { service.setEnabled(true) }
            else { service.setUsageAnalyticsEnabled(true) }
            XCTAssertTrue(recorder.actions.isEmpty)
            if attributionFirst { service.setUsageAnalyticsEnabled(true) }
            else { service.setEnabled(true) }
            XCTAssertEqual(defaults.object(forKey: AppsFlyerAttributionService.consentDefaultsKey) as? Bool, true)
            XCTAssertEqual(recorder.actions, ["initialize"])
            recorder.signalReady()
            XCTAssertEqual(recorder.actions, ["initialize", "start"])
        }
    }

    func testRepeatedChoiceUpdatesDoNotDuplicateInitializationOrSession() throws {
        let recorder = RecordingInstallAttributionTransport()
        let service = try makeService(recorder)
        service.setEnabled(true)
        service.setUsageAnalyticsEnabled(true)
        recorder.signalReady()
        service.setEnabled(true)
        service.setUsageAnalyticsEnabled(true)
        XCTAssertEqual(recorder.actions, ["initialize", "start"])
    }

    func testEitherWithdrawalStopsAndRejectsLateReadyCallbacks() throws {
        let recorder = RecordingInstallAttributionTransport()
        let service = try makeService(recorder)
        service.setEnabled(true)
        service.setUsageAnalyticsEnabled(true)
        recorder.signalReady()
        service.setEnabled(false)
        recorder.signalReady()
        service.setEnabled(false)
        XCTAssertEqual(recorder.actions, ["initialize", "start", "stop"])

        service.setEnabled(true)
        XCTAssertEqual(recorder.actions.last, "resume")
        XCTAssertEqual(recorder.actions.filter { $0 == "start" }.count, 1)
        service.setUsageAnalyticsEnabled(false)
        recorder.signalReady()
        XCTAssertEqual(recorder.actions, ["initialize", "start", "stop", "resume", "stop"])
    }

    func testDecliningBeforeSDKReadyNeverSendsFirstSession() throws {
        let recorder = RecordingInstallAttributionTransport()
        let service = try makeService(recorder)
        service.setEnabled(true)
        service.setUsageAnalyticsEnabled(true)
        service.setEnabled(false)
        recorder.signalReady()
        XCTAssertEqual(recorder.actions, ["initialize", "stop"])
    }

    func testSavedAttributionChoiceStillNeedsActiveUsageAnalyticsOnNewLaunch() throws {
        let defaults = try makeGameDefaults()
        defaults.set(true, forKey: AppsFlyerAttributionService.consentDefaultsKey)
        let recorder = RecordingInstallAttributionTransport()
        let service = try makeService(recorder, defaults: defaults)
        XCTAssertTrue(service.isEnabled)
        service.setUsageAnalyticsEnabled(false)
        XCTAssertTrue(recorder.actions.isEmpty)
        service.setUsageAnalyticsEnabled(true)
        XCTAssertEqual(recorder.actions, ["initialize"])
        service.setEnabled(false)
        let nextRecorder = RecordingInstallAttributionTransport()
        let nextLaunch = try makeService(nextRecorder, defaults: defaults)
        nextLaunch.setUsageAnalyticsEnabled(true)
        XCTAssertFalse(nextLaunch.isEnabled)
        XCTAssertTrue(nextRecorder.actions.isEmpty)
    }

    func testDebugAndTestsRemainSuppressedWithBothSavedChoices() throws {
        let runtimes = [
            AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: true),
            AnalyticsRuntime(arguments: ["--uitesting", "--analytics-debug"], environment: [:], isDebugBuild: true),
            AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: false, isRunningTests: true)
        ]
        for runtime in runtimes {
            let defaults = try makeGameDefaults()
            defaults.set(true, forKey: AppsFlyerAttributionService.consentDefaultsKey)
            let recorder = RecordingInstallAttributionTransport()
            let service = try makeService(recorder, defaults: defaults, runtime: runtime)
            service.setUsageAnalyticsEnabled(true)
            service.setEnabled(true)
            recorder.signalReady()
            XCTAssertTrue(recorder.actions.isEmpty)
        }
    }

    func testAttributionDefaultsOnWithoutSavingAChoiceAndNeedsAValidKey() throws {
        for configuration in [nil, AppsFlyerConfiguration(developerKey: "unit-test-only-not-an-account-key")] {
            let defaults = try makeGameDefaults()
            let recorder = RecordingInstallAttributionTransport()
            let attribution = try makeService(recorder, defaults: defaults, configuration: configuration)
            let firebase = RecordingAnalyticsTransport()
            let analytics = firebase.makeService(defaults, attribution: attribution)
            analytics.configure()
            XCTAssertTrue(firebase.actions.contains(.collection(true)))
            XCTAssertTrue(attribution.isEnabled)
            XCTAssertNil(defaults.object(forKey: AppsFlyerAttributionService.consentDefaultsKey))
            XCTAssertEqual(recorder.actions, configuration == nil ? [] : ["initialize"])
            analytics.setEnabled(false)
            recorder.signalReady()
            XCTAssertTrue(firebase.actions.contains(.collection(false)))
            XCTAssertEqual(recorder.actions, configuration == nil ? [] : ["initialize", "stop"])
        }
    }

    func testQueuedReadinessCannotSurviveWithdrawalAndImmediateReenable() throws {
        let recorder = RecordingInstallAttributionTransport()
        let service = try makeService(recorder)
        let readiness = AttributionSessionReadiness()
        service.setEnabled(true)
        service.setUsageAnalyticsEnabled(true)
        let oldDelivery = readiness.delivery { recorder.signalReady() }
        readiness.invalidate()
        service.setEnabled(false)
        readiness.invalidate()
        service.setEnabled(true)
        oldDelivery()
        XCTAssertEqual(recorder.actions, ["initialize", "stop", "resume"])
        let nextForeground = readiness.delivery { recorder.signalReady() }
        nextForeground()
        XCTAssertEqual(recorder.actions, ["initialize", "stop", "resume", "start"])
    }

    private func makeService(
        _ recorder: RecordingInstallAttributionTransport,
        defaults: UserDefaults? = nil,
        configuration: AppsFlyerConfiguration? = AppsFlyerConfiguration(developerKey: "unit-test-only-not-an-account-key"),
        runtime: AnalyticsRuntime = AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: false)
    ) throws -> AppsFlyerAttributionService {
        // The fixture configuration only reaches a recorder, never the real SDK.
        try AppsFlyerAttributionService(defaults: defaults ?? makeGameDefaults(), configuration: configuration,
                                       transport: recorder, runtime: runtime)
    }
}
#endif
