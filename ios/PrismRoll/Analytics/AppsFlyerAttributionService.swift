import Combine
import Foundation

@MainActor
final class AppsFlyerAttributionService: ObservableObject {
    static let shared = AppsFlyerAttributionService(
        defaults: .standard, configuration: AppsFlyerConfiguration(bundle: .main),
        transport: AppsFlyerAttributionTransport(), runtime: .current
    )
    static let consentDefaultsKey = SharingPreference.installAttribution.rawValue

    @Published private(set) var isEnabled: Bool
    let isAvailable: Bool
    private let defaults: UserDefaults
    private let transport: any InstallAttributionTransport
    private var usageAnalyticsEnabled = false
    private enum State { case suppressed, idle(AppsFlyerConfiguration), collecting, stopped }
    private var state = State.suppressed

    init(defaults: UserDefaults, configuration: AppsFlyerConfiguration?,
         transport: any InstallAttributionTransport, runtime: AnalyticsRuntime) {
        self.defaults = defaults
        self.transport = transport
        isEnabled = SharingPreference.installAttribution.isEnabled(in: defaults)
        isAvailable = configuration != nil
        if runtime.allowsCollection, let configuration { state = .idle(configuration) }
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
        switch (isEnabled && usageAnalyticsEnabled, state) {
        case (true, .idle(let configuration)):
            state = .collecting
            transport.initialize(configuration: configuration) { [weak self] in
                guard let self, case .collecting = self.state else { return }
                self.transport.startSession()
            }
        case (true, .stopped):
            state = .collecting
            transport.resume() // Resuming already starts a session.
        case (false, .collecting):
            state = .stopped
            transport.stop()
        default: break
        }
    }
}
