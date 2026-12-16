import Foundation

enum SharingPreference: String {
    case usageAnalytics = "prismroll.analytics.enabled"
    case crashReports = "prismroll.diagnostics.glitchtip.enabled"
    case installAttribution = "prismroll.analytics.appsflyer.enabled.v1"

    /// A missing value defaults to on without recording a choice for the player.
    func isEnabled(in defaults: UserDefaults) -> Bool {
        if defaults.object(forKey: rawValue) != nil { return defaults.bool(forKey: rawValue) }

        // Keep opt-outs from before the crash reporter moved to GlitchTip.
        let legacyKey = "prismroll.diagnostics.enabled"
        if self == .crashReports, defaults.object(forKey: legacyKey) != nil {
            return defaults.bool(forKey: legacyKey)
        }
        return true
    }
}
