import SwiftUI
import StoreKit

struct SettingsView: View {
    @ObservedObject private var analytics = AnalyticsService.shared
    @ObservedObject private var attribution = AppsFlyerAttributionService.shared
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var ads: AdService
    @EnvironmentObject private var purchases: PurchaseService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var onShowGameCenter: () -> Void = {}

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Sound", isOn: Binding(get: { store.progress.soundEnabled }, set: { store.setSound($0) }))
                        .accessibilityIdentifier("soundToggle")
                    Toggle("Haptics", isOn: Binding(get: { store.progress.hapticsEnabled }, set: { store.setHaptics($0) }))
                        .accessibilityIdentifier("hapticsToggle")
                } header: {
                    Text("Sound & haptics")
                } footer: {
                    Text("Turn both off to play without game sounds or vibrations.")
                }
                Section("Controls") {
                    Toggle("Direction buttons", isOn: Binding(
                        get: { store.progress.directionButtonsEnabled },
                        set: { store.setDirectionButtons($0) }
                    ))
                    .accessibilityIdentifier("directionButtonsToggle")
                    Text("Tap a direction instead of swiping. Each tap rolls to a wall. Named buttons support Voice Control and Switch Control; arrow keys work while the controls are shown during play.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Show extra moves", isOn: Binding(
                        get: { store.progress.perfectFeedbackEnabled },
                        set: { store.setPerfectFeedback($0) }
                    ))
                    .accessibilityIdentifier("perfectFeedbackToggle")
                } header: {
                    Text("Classic")
                } footer: {
                    Text("When a perfect finish is out of reach, the crown breaks and shows the fewest extra moves you’ll need.")
                }
                Section("How to play") {
                    Label("Swipe to roll to a wall. Keep your finger down and drag to change direction.", systemImage: "hand.draw")
                    Label("Cover every open tile in color to complete the maze.", systemImage: "drop")
                    Label("Classic has no clock or move limit. Play at your own pace.", systemImage: "infinity")
                    Label("Time Rush: paint every maze in a round before one shared countdown ends. Your first valid swipe starts the clock. Each completed maze leads straight to the next.", systemImage: "timer")
                    Label("Limited Moves gives you a swipe budget. Blocked swipes never count.", systemImage: "scope")
                    Label("Earn coins from new levels, bonus boards, and challenges. Unlock balls in Collection.", systemImage: "circle.fill")
                    Label("Claim your daily reward and return tomorrow to grow your streak.", systemImage: "flame")
                }.font(.subheadline)
                Section("Game Center") {
                    Button("Achievements & leaderboards", systemImage: "trophy", action: onShowGameCenter)
                        .accessibilityIdentifier("openGameCenter")
                    Text("Earn achievements, compare completed mazes with friends, and keep your best scores on Game Center.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if ads.allowsAdvertising {
                    Section("No Ads") {
                        if purchases.removesAds {
                            Label("No Ads is active", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(Palette.cyan)
                        } else if let product = purchases.product {
                            Button {
                                Task { await purchases.purchase() }
                            } label: {
                                AdaptiveRow {
                                    Label("Remove between-level ads", systemImage: "sparkles")
                                        .fixedSize(horizontal: false, vertical: true)
                                    if dynamicTypeSize < .xxLarge { Spacer(minLength: 8) }
                                    Text(product.displayPrice).fontWeight(.bold)
                                        .fixedSize()
                                }
                            }
                            .disabled(purchases.isBusy)
                            .accessibilityIdentifier("purchaseNoAds")
                            Text("One-time purchase. Optional videos for hints, extra time, extra moves, and bonuses remain available.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(purchases.status).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("purchaseStatus")
                        AdaptiveRow {
                            Button("Restore purchases") { Task { await purchases.restore() } }
                                .disabled(purchases.isBusy)
                                .accessibilityIdentifier("restorePurchases")
                            if dynamicTypeSize < .xxLarge { Spacer() }
                            if purchases.isBusy { ProgressView().tint(Palette.violet) }
                            else if purchases.product == nil && !purchases.removesAds {
                                Button("Retry") { Task { await purchases.load() } }
                            }
                        }
                        if purchases.removesAds {
                            Text("Optional reward videos remain available when you choose to watch one.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section(ads.allowsAdvertising ? "Privacy & ads" : "Privacy") {
                    Toggle("Share usage analytics", isOn: Binding(get: { analytics.isEnabled }, set: { analytics.setEnabled($0) }))
                        .disabled(!analytics.isAvailable)
                        .accessibilityIdentifier("analyticsToggle")
                    Text("Usage analytics is on by default. Prism Roll shares gameplay, feature use, and purchase activity with Google Analytics while this setting is on. Analytics does not receive your name, email, Game Center identity, or advertising identifier.")
                        .font(.caption).foregroundStyle(.secondary)
                    if attribution.isAvailable {
                        Toggle("Share install attribution", isOn: Binding(get: { attribution.isEnabled }, set: { attribution.setEnabled($0) }))
                            .disabled(!analytics.isEnabled && !attribution.isEnabled)
                            .accessibilityIdentifier("attributionToggle")
                        Text("Install attribution is on by default. AppsFlyer receives install and session details, campaign attribution, app and device information, IP address, and an installation identifier. Advertising and vendor identifiers, personalized ads, and sharing with ad partners are disabled. Turning off this setting or usage analytics stops new AppsFlyer measurement.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    NavigationLink(destination: PrivacyPolicyView()) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("privacyPolicy")
                    if let supportURL = URL(string: "https://thoughtahead.com/prism-roll/support.html") {
                        Link(destination: supportURL) {
                            Label("Contact support", systemImage: "questionmark.circle")
                        }
                        .accessibilityIdentifier("supportWebsite")
                    }
                    Text("Maze saves, coins, and collection stay on this device. Game Center syncs achievements and scores when signed in.")
                        .font(.subheadline)
                    if ads.allowsAdvertising {
                        Text("Ads may appear between levels. Reward videos are always optional.")
                            .font(.subheadline)
                        if ads.privacyForm != nil {
                            Button("Manage ad privacy", action: ads.presentPrivacyOptions)
                                .disabled(ads.isBusy || ads.isUpdatingConsent)
                                .accessibilityIdentifier("manageAdPrivacy")
                        }
                        Text(ads.statusMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("Prism Roll · 1.0\nFind your flow. Paint your path.")
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .tint(Palette.violet)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .task { await purchases.load() }
    }
}
