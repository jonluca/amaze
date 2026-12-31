import Combine
import Foundation
import StoreKit

/// StoreKit is the source of truth. No local flag can create a paid entitlement.
@MainActor
final class PurchaseService: ObservableObject {
    enum PurchaseOutcome: String {
        case success, cancelled, pending, unavailable, unverified, inactive, failed, unknown
        case deliveryPending = "delivery_pending"
    }

    enum CoinNotice: Equatable {
        case shop(String?), credited(Int), retryDelivery
    }

    typealias Wallet = @MainActor (CoinPurchase) throws -> CoinDeliveryResult

    @Published private(set) var product: Product?
    @Published private(set) var coinProducts: [Product] = []
    @Published private(set) var removesAds = false
    @Published private(set) var isBusy = false
    @Published private(set) var status = "Checking purchases…"
    @Published private(set) var coinNotice = CoinNotice.shop("Checking coin packs…")
    private let productID: String
    private let analytics: any AnalyticsRecording
    private let purchaseAnalytics: any PurchaseAnalyticsRecording
    private var updatesTask: Task<Void, Never>?
    private var deliverCoins: Wallet?

    var coinStatus: String? {
        switch coinNotice {
        case .shop(let message): message
        case .credited(let coins): "Added \(coins.formatted()) coins."
        case .retryDelivery: "Your purchase is saved by the App Store. Reopen the shop to finish adding your coins."
        }
    }

    init(bundle: Bundle = .main,
         analytics: (any AnalyticsRecording)? = nil,
         purchaseAnalytics: (any PurchaseAnalyticsRecording)? = nil,
         deliverCoins: Wallet? = nil) {
        let configured = (bundle.object(forInfoDictionaryKey: "PrismRemoveAdsProductID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        productID = configured.flatMap { $0.isEmpty ? nil : $0 } ?? "com.jonluca.prismroll.removeads"
        self.analytics = analytics ?? AnalyticsService.shared
        self.purchaseAnalytics = purchaseAnalytics ?? AnalyticsService.shared
        self.deliverCoins = deliverCoins
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { break }
                await self?.receive(result)
            }
        }
    }

    deinit { updatesTask?.cancel() }

    /// The wallet must commit both the currency and transaction ID before returning.
    func configureCoinDelivery(_ delivery: @escaping Wallet) {
        deliverCoins = delivery
    }

    func load() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await refreshEntitlements()
        await recoverUnfinishedPurchases()
        do {
            let products = try await Product.products(for: [productID] + CoinPack.catalog.map(\.id))
            product = products.first { $0.id == productID && $0.type == .nonConsumable }
            coinProducts = CoinPack.catalog.compactMap { pack in
                products.first { $0.id == pack.id && $0.type == .consumable }
            }
            status = removesAds ? "Between-level ads are removed. Optional reward videos remain available." :
                product == nil ? "No Ads is not available from the App Store yet." :
                "Remove between-level ads with a one-time purchase."
            if case .shop = coinNotice {
                coinNotice = .shop(coinProducts.isEmpty ? "Coin packs are unavailable. Try again later." : nil)
            }
        } catch {
            product = nil
            coinProducts = []
            status = removesAds ? "No Ads is active. The store could not refresh right now." :
                "The App Store could not load this purchase. Try again later."
            coinNotice = .shop("The App Store could not load coin packs. Try again later.")
        }
    }

    func restore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            await recoverUnfinishedPurchases()
            status = removesAds ? "No Ads restored." : "No active No Ads purchase was found for this Apple account."
        } catch {
            status = "Purchases could not be restored. Please try again."
        }
    }

    func purchaseCoins(productID id: String) async {
        guard !isBusy else { return }
        let unavailable = "This coin pack is unavailable. Try again later."
        guard CoinPack.byID[id] != nil else { coinNotice = .shop(unavailable); return }
        let pack = deliverCoins == nil ? nil : coinProducts.first { $0.id == id }
        await purchase(pack, id: id, unavailable: unavailable) { coinNotice = .shop($0) }
    }

    func purchase() async {
        guard !isBusy else { return }
        await purchase(product, id: productID, unavailable: "No Ads is not available from the App Store yet.") { status = $0 }
    }

    /// Only explicit attempts enter the analytics funnel. Updates and recovery use receive directly.
    private func purchase(_ requested: Product?, id: String, unavailable: String, report: (String) -> Void) async {
        isBusy = true
        analytics.record("purchase_started", parameters: ["product_id": .text(id)])
        var outcome = PurchaseOutcome.unavailable
        defer {
            isBusy = false
            analytics.record("purchase_result", parameters: ["product_id": .text(id), "result": .text(outcome.rawValue)])
        }
        guard let requested else { report(unavailable); return }
        do {
            switch try await requested.purchase() {
            case .success(let result): outcome = await receive(result, expected: requested)
            case .userCancelled: throw StoreKitError.userCancelled
            case .pending:
                outcome = .pending
                report("Your purchase is awaiting approval.")
            @unknown default:
                outcome = .unknown
                report("The App Store could not complete this purchase.")
            }
        } catch StoreKitError.userCancelled {
            outcome = .cancelled
            report("Purchase cancelled.")
        } catch {
            outcome = .failed
            report("The purchase could not complete. Please try again.")
        }
    }

    /// Never replay finished consumables, which may already have been spent.
    func recoverUnfinishedPurchases() async {
        for await result in Transaction.unfinished {
            guard !Task.isCancelled else { return }
            await receive(result)
        }
    }

    private func refreshEntitlements() async {
        removesAds = await Transaction.currentEntitlements.contains { @Sendable [productID] result in
            guard case .verified(let transaction) = result else { return false }
            return transaction.productID == productID && transaction.productType == .nonConsumable && Self.isActive(transaction)
        }
    }

    private nonisolated static func isActive(_ transaction: Transaction) -> Bool {
        transaction.revocationDate == nil && !transaction.isUpgraded && (transaction.expirationDate ?? .distantFuture) > Date()
    }

    @discardableResult
    func receive(_ result: VerificationResult<Transaction>, expected: Product? = nil) async -> PurchaseOutcome {
        guard case .verified(let transaction) = result,
              expected.map({ $0.id == transaction.productID && $0.type == transaction.productType }) ?? true else {
            if expected?.type == .consumable { coinNotice = .shop("The purchase could not be verified. No coins were added.") }
            if expected?.type == .nonConsumable { status = "The purchase could not be verified. No entitlement was changed." }
            return .unverified
        }
        switch transaction.productType {
        case .consumable where CoinPack.byID[transaction.productID] != nil:
            return await creditCoins(transaction)
        case .nonConsumable where transaction.productID == productID:
            await refreshEntitlements()
            if removesAds, Self.isActive(transaction) { purchaseAnalytics.recordVerifiedPurchase(transaction) }
            await transaction.finish()
            if expected == nil {
                status = removesAds ? "No Ads is active." : "No Ads is no longer active for this account."
            } else {
                status = removesAds ? "No Ads is active. Thank you!" : "This purchase is not currently active."
            }
            return removesAds ? .success : .inactive
        default: return .unverified
        }
    }

    private func creditCoins(_ transaction: Transaction) async -> PurchaseOutcome {
        guard Self.isActive(transaction) else {
            await transaction.finish()
            coinNotice = .shop("This purchase is no longer active. No coins were added.")
            return .inactive
        }
        guard let deliverCoins else { return .deliveryPending }
        let purchase = CoinPurchase(transactionID: String(transaction.id), productID: transaction.productID,
                                    quantity: transaction.purchasedQuantity)
        guard purchase.coins != nil else {
            coinNotice = .shop("The purchase could not be verified. No coins were added.")
            return .unverified
        }
        do {
            // Commit the wallet and its notice together. A duplicate update must
            // not erase the fresh credit while StoreKit finishes the purchase.
            switch (try deliverCoins(purchase), coinNotice) {
            case (.credited(let coins), _): coinNotice = .credited(coins)
            case (.alreadyDelivered, .credited): break
            case (.alreadyDelivered, _): coinNotice = .shop("This purchase is already in your balance.")
            }
            purchaseAnalytics.recordVerifiedPurchase(transaction)
            await transaction.finish()
            return .success
        } catch {
            coinNotice = .retryDelivery
            return .deliveryPending
        }
    }
}
