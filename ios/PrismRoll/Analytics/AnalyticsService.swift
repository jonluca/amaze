import Combine
import Foundation
import StoreKit

@MainActor
final class AnalyticsService: ObservableObject, AnalyticsRecording, PurchaseAnalyticsRecording {
    static let shared = AnalyticsService(defaults: .standard, transport: FirebaseAnalyticsTransport(),
                                         runtime: .current, attribution: .shared)
    static let consentDefaultsKey = SharingPreference.usageAnalytics.rawValue
    private static let handledPurchaseDefaultsKey = "prismroll.analytics.handledPurchases.v1"
    private static let purchasePeriodDefaultsKey = "prismroll.analytics.purchasePeriodStart.v1"

    private enum State: Equatable {
        case unavailable, idle, stopped
        case collecting(startedAt: ContinuousClock.Instant, purchasesSince: Date)
    }

    @Published private var state: State
    @Published private(set) var isEnabled: Bool
    var isAvailable: Bool { state != .unavailable }

    private let defaults: UserDefaults
    private let transport: any AnalyticsTransport
    private let runtime: AnalyticsRuntime
    private let attribution: AppsFlyerAttributionService?
    private let dateProvider: () -> Date
    private var purchaseRevenuePolicy: PurchaseRevenuePolicy

    private var session: (startedAt: ContinuousClock.Instant, purchasesSince: Date)? {
        guard isEnabled, case let .collecting(startedAt, purchasesSince) = state else { return nil }
        return (startedAt, purchasesSince)
    }

    init(defaults: UserDefaults, transport: any AnalyticsTransport, runtime: AnalyticsRuntime,
         attribution: AppsFlyerAttributionService? = nil,
         dateProvider: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.transport = transport
        self.runtime = runtime
        self.attribution = attribution
        self.dateProvider = dateProvider
        isEnabled = SharingPreference.usageAnalytics.isEnabled(in: defaults)
        state = transport.isAvailable ? .idle : .unavailable
        purchaseRevenuePolicy = PurchaseRevenuePolicy(
            handledTransactionIDs: Set(defaults.stringArray(forKey: Self.handledPurchaseDefaultsKey) ?? [])
        )
    }

    func configure() {
        defer { attribution?.setUsageAnalyticsEnabled(session != nil) }
        guard runtime.allowsCollection else { return }
        switch (isEnabled, state) {
        case (true, .idle), (true, .stopped):
            // Purchases can span launches. Ad callbacks must belong to this session.
            let since = defaults.object(forKey: Self.purchasePeriodDefaultsKey) as? Date ?? startPurchasePeriod()
            guard state != .idle || transport.configure() else {
                state = .unavailable
                return
            }
            transport.setAnalyticsConsent(granted: true)
            transport.setCollectionEnabled(true)
            state = .collecting(startedAt: .now, purchasesSince: since)
        case (false, .collecting):
            state = .stopped
            transport.setCollectionEnabled(false)
            transport.setAnalyticsConsent(granted: false)
            transport.resetAnalyticsData()
            // Resetting analytics state must never restore advertising consent.
            transport.setAnalyticsConsent(granted: false)
        default: break
        }
    }

    /// The setting lives outside the game save, so resetting progress does not change it.
    func setEnabled(_ enabled: Bool) {
        if enabled, !isEnabled { startPurchasePeriod() }
        defaults.set(enabled, forKey: Self.consentDefaultsKey)
        isEnabled = enabled
        configure()
    }

    func record(_ name: String, parameters: [String: AnalyticsValue] = [:]) {
        guard session != nil else { return }
        transport.record(name, parameters: parameters.mapValues(\.value))
    }

    func screen(_ name: String) {
        record("screen_view", parameters: ["screen_name": .text(name), "screen_class": .text("PrismRoll")])
    }

    /// A separate SDK receipt diagnostic, never a second automatic revenue event.
    func recordAdRevenue(value: Double, currency: String, precision: Int, format: PaidAdFormat, occurredAt: ContinuousClock.Instant) {
        guard let session, occurredAt >= session.startedAt,
              value.isFinite, value >= 0, currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (65...90).contains($0) }) else { return }
        // Custom field names keep this diagnostic out of standard revenue/event-value sums.
        transport.record("ad_revenue_paid", parameters: [
            "ad_value": value, "ad_currency": currency,
            "ad_value_precision": precision, "ad_format": format.rawValue
        ])
    }

    func recordVerifiedPurchase(_ transaction: Transaction) {
        guard runtime.allowsCollection, transaction.revocationDate == nil, !transaction.isUpgraded else { return }
        // Remember suppressed purchases too: enabling analytics later must not replay
        // a purchase already handled while opted out. This deduplication ledger is local.
        let decision = purchaseRevenuePolicy.consume(
            transactionID: String(transaction.id), purchasedAt: transaction.purchaseDate,
            collectionPeriodStart: session?.purchasesSince
        )
        guard decision != .duplicate else { return }
        defaults.set(purchaseRevenuePolicy.handledTransactionIDs.sorted(), forKey: Self.handledPurchaseDefaultsKey)
        guard decision == .report else { return }
        transport.recordVerifiedPurchase(transaction)
    }

    @discardableResult
    private func startPurchasePeriod() -> Date {
        let start = dateProvider()
        defaults.set(start, forKey: Self.purchasePeriodDefaultsKey)
        return start
    }
}
