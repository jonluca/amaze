import StoreKit
import SwiftUI

struct CoinShopView: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var purchases: PurchaseService
    @EnvironmentObject private var ads: AdService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var rewardStatus: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your balance").font(.subheadline).foregroundStyle(.secondary)
                        CoinBadge(amount: store.progress.points)
                            .accessibilityLabel("\(store.progress.points.formatted()) coins")
                            .accessibilityIdentifier("coinShopBalance")
                    }
                    .padding(.vertical, 4)
                }

                if ads.allowsAdvertising || ads.instantRewards {
                    Section {
                        if ads.canOfferReward {
                            let amount = "\(GameStore.videoCoinReward) coins"
                            let instant = ads.instantRewards
                            offer(Text(instant ? "Claim" : "Watch ad"), action: claimCoins) {
                                Label(amount, systemImage: instant ? "gift" : "play.rectangle")
                            }
                            .disabled(purchases.isBusy && !instant)
                            .accessibilityLabel(instant ? "Claim \(amount)" : "Watch an ad for \(amount)")
                            .accessibilityIdentifier(instant ? "claimTestFlightCoins" : "watchCoinAd")
                        } else {
                            let loading = ads.rewardedAvailability == .loading
                            Label(loading ? "Loading a video…" : "No video available right now.", systemImage: "play.rectangle")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Check for a video") { ads.prepare() }
                                .disabled(ads.isBusy || loading)
                                .accessibilityIdentifier("retryCoinAd")
                        }
                        if let rewardStatus {
                            Text(rewardStatus).foregroundStyle(.secondary)
                                .accessibilityIdentifier("coinAdStatus")
                        }
                    } header: {
                        Text("Free coins")
                    } footer: {
                        if !ads.instantRewards { Text("Earn \(GameStore.videoCoinReward) coins per completed video.") }
                    }
                }

                Section {
                    ForEach(purchases.coinProducts, id: \.id) { product in
                        if let pack = CoinPack.byID[product.id] {
                            offer(Text(product.displayPrice).fontWeight(.semibold)) {
                                Task { await purchases.purchaseCoins(productID: product.id) }
                            } label: {
                                CoinBadge(amount: pack.coins)
                            }
                            .disabled(purchases.isBusy)
                            .accessibilityLabel("Buy \(pack.coins.formatted()) coins for \(product.displayPrice)")
                            .accessibilityIdentifier("buyCoins_\(pack.coins)")
                        }
                    }
                    if purchases.isBusy {
                        ProgressView("Contacting the App Store…")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let message = purchases.coinStatus {
                        Text(message)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("coinPurchaseStatus")
                    }
                    if purchases.coinProducts.isEmpty && !purchases.isBusy {
                        Button("Reload coin packs") { Task { await purchases.load() } }
                            .accessibilityIdentifier("reloadCoinPacks")
                    }
                } header: {
                    Text("Coin packs")
                } footer: {
                    Text("Coins are saved on this device. Finished coin purchases cannot be restored after deleting the app.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Coins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("coinShopDone")
                }
            }
            .interactiveDismissDisabled(purchases.isBusy || store.isRewardPending)
            .task { ads.prepare(); await purchases.load() }
        }
        .tint(Palette.violet)
    }

    private func offer(_ price: Text, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            AdaptiveRow(threshold: .accessibility1, vertical: 8) {
                label()
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 12) }
                price.foregroundStyle(Palette.violet)
            }
            .frame(minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isRewardPending || ads.isBusy)
    }

    private func claimCoins() {
        guard ads.canOfferReward, let requestID = store.beginCoinReward() else { return }
        rewardStatus = nil
        ads.requestReward(placement: .coinShop, onReward: { source in
            let amount = store.claimCoinReward(requestID, source: source)
            rewardStatus = amount > 0 ? "Added \(amount) coins." : "Coins could not be saved. Please try again."
        }, onDismiss: {
            store.finishReward()
            if rewardStatus == nil && !ads.instantRewards { rewardStatus = "Complete a video to earn coins." }
        })
    }
}
