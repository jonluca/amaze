#if canImport(UIKit)
import StoreKit
import StoreKitTest
import XCTest
@testable import PrismRoll

@MainActor
final class PurchaseRevenueAnalyticsTests: XCTestCase {
    private let smallPack = "com.jonluca.prismroll.coins.1000"

    func testConsentChangesNeverBackfillSuppressedPurchases() async throws {
        try makeStoreKitSession()
        let defaults = try makeGameDefaults()
        let transport = RecordingAnalyticsTransport()
        let analytics = transport.makeService(defaults)
        analytics.setEnabled(false)
        let first = try await buyTransaction()
        analytics.recordVerifiedPurchase(first)
        XCTAssertTrue(transport.actions.isEmpty)
        XCTAssertTrue(transport.events.isEmpty)
        XCTAssertTrue(transport.transactions.isEmpty)

        analytics.setEnabled(true)
        analytics.recordVerifiedPurchase(first)
        XCTAssertTrue(transport.transactions.isEmpty)
        let second = try await buyTransaction()
        analytics.recordVerifiedPurchase(second)
        XCTAssertEqual(transport.transactions.map(\.id), [second.id])

        analytics.setEnabled(false)
        let third = try await buyTransaction()
        analytics.recordVerifiedPurchase(third)
        analytics.setEnabled(true)
        analytics.recordVerifiedPurchase(third)
        analytics.recordVerifiedPurchase(second)
        XCTAssertEqual(transport.transactions.map(\.id), [second.id])
    }

    func testRevenueIsDeduplicatedAcrossRecoveryAndServiceRecreation() async throws {
        try makeStoreKitSession()
        let defaults = try makeGameDefaults()
        let firstTransport = RecordingAnalyticsTransport()
        let first = firstTransport.makeService(defaults)
        first.setEnabled(true)
        let transaction = try await buyTransaction()
        first.recordVerifiedPurchase(transaction)
        first.recordVerifiedPurchase(transaction)
        XCTAssertEqual(firstTransport.transactions.map(\.id), [transaction.id])

        let secondTransport = RecordingAnalyticsTransport()
        let second = secondTransport.makeService(defaults)
        second.configure()
        second.recordVerifiedPurchase(transaction)
        XCTAssertTrue(secondTransport.transactions.isEmpty)
        let next = try await buyTransaction()
        second.recordVerifiedPurchase(next)
        XCTAssertEqual(secondTransport.transactions.map(\.id), [next.id])
    }

    func testDebugAndTestsCannotSendPurchaseRevenueEvenWithSavedConsent() async throws {
        try makeStoreKitSession()
        let transaction = try await buyTransaction()
        let runtimes = [
            AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: true),
            AnalyticsRuntime(arguments: ["--uitesting", "--analytics-debug"], environment: [:], isDebugBuild: true),
            AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: false, isRunningTests: true)
        ]
        for runtime in runtimes {
            let defaults = try makeGameDefaults()
            defaults.set(true, forKey: AnalyticsService.consentDefaultsKey)
            let transport = RecordingAnalyticsTransport()
            let analytics = AnalyticsService(defaults: defaults, transport: transport, runtime: runtime)
            analytics.configure()
            analytics.recordVerifiedPurchase(transaction)
            XCTAssertTrue(transport.actions.isEmpty)
            XCTAssertTrue(transport.events.isEmpty)
            XCTAssertTrue(transport.transactions.isEmpty)
        }
    }

    func testHistoricalRestoresAndExistingOptInMigrationDoNotBackfillRevenue() async throws {
        try makeStoreKitSession()
        let historicalPurchase = try await buyTransaction()
        for alreadyEnabled in [false, true] {
            let defaults = try makeGameDefaults()
            if alreadyEnabled { defaults.set(true, forKey: AnalyticsService.consentDefaultsKey) }
            let transport = RecordingAnalyticsTransport()
            let analytics = AnalyticsService(
                defaults: defaults, transport: transport,
                runtime: AnalyticsRuntime(arguments: [], environment: [:], isDebugBuild: false),
                dateProvider: { historicalPurchase.purchaseDate.addingTimeInterval(60) }
            )
            analytics.configure()
            analytics.recordVerifiedPurchase(historicalPurchase)
            XCTAssertTrue(transport.transactions.isEmpty)
        }
    }

    func testVerifiedNoAdsAndCoinsReachSDKOnceWithoutRestoreRevenue() async throws {
        try makeStoreKitSession()
        let transport = RecordingAnalyticsTransport()
        let analytics = transport.makeService(try makeGameDefaults())
        analytics.setEnabled(true)
        var delivered: Set<String> = []
        let purchases = PurchaseService(analytics: analytics, purchaseAnalytics: analytics) { purchase in
            guard delivered.insert(purchase.transactionID).inserted else { return .alreadyDelivered }
            return .credited(1_000)
        }
        await purchases.load()
        await purchases.purchase()
        await purchases.purchaseCoins(productID: smallPack)
        await purchases.recoverUnfinishedPurchases()
        await purchases.restore()
        await purchases.load()

        XCTAssertTrue(purchases.removesAds)
        XCTAssertEqual(transport.transactions.count, 2)
        XCTAssertEqual(Set(transport.transactions.map(\.id)).count, 2)
        XCTAssertEqual(Set(transport.transactions.map(\.productID)), [smallPack, "com.jonluca.prismroll.removeads"])
        XCTAssertFalse(transport.events.contains { $0.name == "in_app_purchase" }, "Only the StoreKit-specific Firebase API owns revenue")
    }

    func testCoinsReportOnlyAfterDurableDeliveryAndNotAgainOnRecovery() async throws {
        try makeStoreKitSession()
        let transport = RecordingAnalyticsTransport()
        let analytics = transport.makeService(try makeGameDefaults())
        analytics.setEnabled(true)
        let purchases = PurchaseService(purchaseAnalytics: analytics) { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }
        await purchases.load()
        await purchases.purchaseCoins(productID: smallPack)
        XCTAssertTrue(transport.transactions.isEmpty)
        purchases.configureCoinDelivery { _ in .credited(1_000) }
        await purchases.recoverUnfinishedPurchases()
        await purchases.recoverUnfinishedPurchases()
        await purchases.restore()
        XCTAssertEqual(transport.transactions.count, 1)
    }

    func testCancelledPendingAndUnverifiedPurchasesProduceNoRevenue() async throws {
        let session = try makeStoreKitSession()
        let transport = RecordingAnalyticsTransport()
        let analytics = transport.makeService(try makeGameDefaults())
        analytics.configure()
        // Create the fixture before simulating cancellation and a pending Ask to Buy request.
        let transaction = try await buyTransaction()
        let purchases = PurchaseService(purchaseAnalytics: analytics)
        await purchases.load()
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        await purchases.purchase()
        try await session.setSimulatedError(nil, forAPI: .purchase)
        session.askToBuyEnabled = true
        await purchases.purchase()
        let product = try XCTUnwrap(purchases.coinProducts.first { $0.id == smallPack })
        let outcome = await purchases.receive(.unverified(transaction, .invalidSignature), expected: product)
        XCTAssertEqual(outcome, .unverified)
        XCTAssertTrue(transport.transactions.isEmpty)
    }

    private func buyTransaction() async throws -> Transaction {
        let products = try await Product.products(for: [smallPack])
        let product = try XCTUnwrap(products.first)
        guard case .success(.verified(let transaction)) = try await product.purchase() else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        // Otherwise StoreKit can return the same unfinished consumable on the next purchase.
        await transaction.finish()
        return transaction
    }
}
#endif
