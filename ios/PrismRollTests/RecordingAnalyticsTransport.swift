#if canImport(UIKit)
import StoreKit
@testable import PrismRoll

@MainActor
final class RecordingAnalyticsTransport: AnalyticsTransport {
    enum Action: Equatable { case configure, consent(Bool), collection(Bool), reset }

    var isAvailable = true
    var configureSucceeds = true
    private(set) var actions: [Action] = []
    private(set) var events: [(name: String, parameters: [String: Any])] = []
    private(set) var transactions: [Transaction] = []

    func makeService(_ defaults: UserDefaults, attribution: AppsFlyerAttributionService? = nil) -> AnalyticsService {
        AnalyticsService(defaults: defaults, transport: self,
                         runtime: AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: false),
                         attribution: attribution)
    }

    func configure() -> Bool { actions.append(.configure); return configureSucceeds }
    func setCollectionEnabled(_ enabled: Bool) { actions.append(.collection(enabled)) }
    func setAnalyticsConsent(granted: Bool) { actions.append(.consent(granted)) }
    func resetAnalyticsData() { actions.append(.reset) }
    func record(_ name: String, parameters: [String: Any]) { events.append((name, parameters)) }
    func recordVerifiedPurchase(_ transaction: Transaction) { transactions.append(transaction) }
}
#endif
