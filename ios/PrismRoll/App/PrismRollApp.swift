import SwiftUI
import GoogleMobileAds

@main
struct PrismRollApp: App {
    init() {
        MobileAds.shared.disableSDKCrashReporting()
        AnalyticsService.shared.configure()
        _store = StateObject(wrappedValue: GameStore())
    }

    @StateObject private var store: GameStore
    @StateObject private var ads = AdService()
    @StateObject private var duel = DuelService()
    @StateObject private var gameCenter = GameCenterService()
    @StateObject private var gameActivities = GameCenterActivityCoordinator()
    @StateObject private var purchases = PurchaseService()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(ads)
                .environmentObject(duel)
                .environmentObject(gameCenter)
                .environmentObject(gameActivities)
                .environmentObject(purchases)
                .preferredColorScheme(.dark)
        }
    }
}
