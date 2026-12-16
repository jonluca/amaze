import Foundation

enum SharingPreference: String {
    case usageAnalytics = "prismroll.analytics.enabled"
    case installAttribution = "prismroll.analytics.appsflyer.enabled.v1"

    /// A missing value defaults to on without recording a choice for the player.
    func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: rawValue) == nil || defaults.bool(forKey: rawValue)
    }
}
