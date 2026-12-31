import AppsFlyerLib
import Foundation
import OSLog

@MainActor
final class AppsFlyerAttributionTransport: InstallAttributionTransport {
    private var sdk: AppsFlyerLib?
    private let readiness = AttributionSessionReadiness()
    #if DEBUG
    private let logger = ProcessInfo.processInfo.arguments.contains("--analytics-debug")
        ? Logger(subsystem: "com.jonluca.prismroll", category: "AppsFlyerQA") : nil
    #endif

    func initialize(configuration: AppsFlyerConfiguration, sessionReady: @escaping @MainActor () -> Void) {
        // Defer shared() until both settings and the runtime allow measurement.
        let sdk = AppsFlyerLib.shared()
        self.sdk = sdk
        recordDiagnostic("initialize_requested")
        applyPrivacy(to: sdk)
        recordPrivacyDiagnostics(sdk, stage: "before_initialize")
        sdk.initialize(devKey: configuration.developerKey, appId: AppsFlyerConfiguration.appleAppID)
        recordDiagnostic("configuration_app_id_matches=\(sdk.appleAppID == AppsFlyerConfiguration.appleAppID)")
        recordDiagnostic("configuration_dev_key_matches=\(sdk.appsFlyerDevKey == configuration.developerKey)")
        recordPrivacyDiagnostics(sdk, stage: "after_initialize")
        sdk.isStopped = false
        sdk.registerSessionReadyListener { [weak self] in
            guard let self else { return }
            self.recordDiagnostic("session_ready")
            // The SDK documents this Objective-C callback as main-queue delivered.
            // Normalize the SDK boundary explicitly for Swift actor isolation.
            let deliver = self.readiness.delivery(sessionReady)
            DispatchQueue.main.async { deliver() }
        }
    }

    func startSession() {
        #if DEBUG
        if let logger {
            logger.notice("start_requested")
            sdk?.start { _, error in
                // Never log the response dictionary, request payload, key or device ID.
                if let error {
                    let sdkError = error as NSError
                    let underlying = sdkError.userInfo[NSUnderlyingErrorKey] as? NSError
                    logger.notice("server_response_error_code=\(sdkError.code) underlying_code=\(underlying?.code ?? 0)")
                } else {
                    logger.notice("server_response_accepted")
                }
            }
            return
        }
        #endif
        sdk?.start()
    }

    func stop() {
        recordDiagnostic("stop_requested")
        readiness.invalidate()
        sdk?.isStopped = true
    }

    func resume() {
        guard let sdk else { return }
        recordDiagnostic("resume_requested")
        readiness.invalidate()
        applyPrivacy(to: sdk)
        sdk.isStopped = false
    }

    private func applyPrivacy(to sdk: AppsFlyerLib) {
        // The Strict binary removes IDFA collection code. Keep its remaining optional
        // identifiers, advertising integrations and partner postbacks disabled too.
        sdk.disableIDFVCollection = true
        sdk.disableSKAdNetwork = true
        sdk.disableAppleAdsAttribution = true
        sdk.shouldCollectDeviceName = false
        sdk.isDebug = false
        sdk.enableTCFDataCollection(false)
        sdk.setSharingFilterForPartners(["all"])
        sdk.setConsentData(AppsFlyerConsent(
            // This field controls advertising-data use independently of usage analytics.
            isUserSubjectToGDPR: nil, hasConsentForDataUsage: false,
            hasConsentForAdsPersonalization: false, hasConsentForAdStorage: false
        ))
    }

    // Keep diagnostic SDK reads behind the same debug-only gate as the logs.
    private func recordDiagnostic(_ message: @autoclosure () -> String) {
        #if DEBUG
        guard let logger else { return }
        let text = message()
        logger.notice("\(text, privacy: .public)")
        #endif
    }

    private func recordPrivacyDiagnostics(_ sdk: AppsFlyerLib, stage: String) {
        recordDiagnostic("\(stage)_idfv_disabled=\(sdk.disableIDFVCollection)")
        recordDiagnostic("\(stage)_skan_disable_public_getter=\(sdk.disableSKAdNetwork)")
        recordDiagnostic("\(stage)_apple_ads_disabled=\(sdk.disableAppleAdsAttribution)")
        recordDiagnostic("\(stage)_partner_sharing_disabled=\(sdk.sharingFilter == ["all"])")
    }
}
