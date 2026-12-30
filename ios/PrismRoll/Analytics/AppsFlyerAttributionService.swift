import Combine
import Foundation

@MainActor
final class AppsFlyerAttributionService: ObservableObject, InstallAttributionConsentUpdating {
    static let shared = AppsFlyerAttributionService(
        defaults: .standard, configuration: AppsFlyerConfiguration(bundle: .main),
        transport: AppsFlyerAttributionTransport(), runtime: .current
    )
    static let consentDefaultsKey = SharingPreference.installAttribution.rawValue

    @Published private(set) var isEnabled: Bool
    let isAvailable: Bool
    private let defaults: UserDefaults
    private let configuration: AppsFlyerConfiguration?
    private let transport: any InstallAttributionTransport
    private let runtime: AnalyticsRuntime
    private var usageAnalyticsEnabled = false
    private enum State { case idle, collecting, stopped }
    private var state = State.idle

    init(defaults: UserDefaults, configuration: AppsFlyerConfiguration?,
         transport: any InstallAttributionTransport, runtime: AnalyticsRuntime) {
        self.defaults = defaults
        self.configuration = configuration
        self.transport = transport
        self.runtime = runtime
        isEnabled = SharingPreference.installAttribution.isEnabled(in: defaults)
        isAvailable = configuration != nil
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.consentDefaultsKey)
        isEnabled = enabled
        applyChoice()
    }

    func setUsageAnalyticsEnabled(_ enabled: Bool) {
        usageAnalyticsEnabled = enabled
        applyChoice()
    }

    private func applyChoice() {
        guard runtime.allowsCollection, isEnabled, usageAnalyticsEnabled,
              let configuration else {
            if state == .collecting {
                state = .stopped
                transport.stop()
            }
            return
        }
        switch state {
        case .collecting: return
        case .stopped:
            state = .collecting
            // AppsFlyer's stop(false) resumes the SDK. Do not also call start here.
            transport.resume()
        case .idle:
            state = .collecting
            transport.initialize(configuration: configuration) { [weak self] in
                guard let self, self.state == .collecting else { return }
                self.transport.startSession()
            }
        }
    }
}
