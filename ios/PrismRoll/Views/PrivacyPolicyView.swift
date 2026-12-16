import SwiftUI

struct PrivacyPolicyView: View {
    private let attribution = AppsFlyerAttributionService.shared

    var body: some View {
        Form {
            policySection("About this policy", text: "Prism Roll saves your solo game on your device. Online features use services provided by Google and Apple.\n\nPublisher: JonLuca De Caro\nLast updated December 16, 2026.\nPrivacy contact: privacy@thoughtahead.com")

            policySection("Your saved game", text: "Prism Roll stores maze progress, active runs and timers, earned coins, unlocked skins, selected worlds, daily and milestone reward history, and sound/haptic preferences on your device. The app uses this information to resume play and prevent duplicate rewards. Solo play does not require a publisher account, and this version does not upload solo saves to a publisher-operated game server.\n\nDeleting the app removes its local saves; offloading the app keeps its data. Device backups may include saved app data according to your Apple settings. You can manage app storage and device backups in iOS Settings. Prism Roll does not provide its own cloud-save or account-transfer service.")

            policySection("Optional usage analytics", text: "Usage analytics is on by default. If you previously turned it off or chose “Not now,” it stays off. When sharing is on, Prism Roll uses Google Analytics for Firebase to understand sessions, returning players, screens, modes, level outcomes, hints, rewards, collection choices, purchase activity, and which campaigns bring people to the app. This can include Apple Ads attribution information and verified purchase information such as product, value, currency, and transaction-derived fields. Analytics also measures ad impressions and associated revenue when available. Analytics uses a random app-instance identifier and app/device information; Google may derive approximate location from network information. We do not send your name, email, Game Center identity, saved maze layout, or payment-card details. Analytics advertising-identifier and vendor-identifier collection are disabled, and analytics advertising consent remains denied.\n\nYou can turn Share usage analytics on or off in Settings → Privacy & ads. Turning it off stops future collection and resets the Firebase Analytics identifier on this device. It does not delete reports already received by Google. Only new purchases made while sharing is on are reported. Restoring an older purchase does not report new revenue. A local record prevents the app from reporting a handled transaction again. This choice is separate from advertising privacy choices.")

            if attribution.isAvailable {
                policySection("Optional install attribution", text: "Install attribution is on by default. When both Share install attribution and Share usage analytics are on, Prism Roll uses AppsFlyer to measure installs, app sessions, and which campaigns bring people to the app. AppsFlyer receives installation and session information, attribution information when available, app and device information, IP address, and an AppsFlyer installation identifier. Approximate location may be derived from network information. We do not provide your name, email, Game Center identity, purchase or ad revenue, payment-card details, saved maze, or challenge links to AppsFlyer. AppsFlyer advertising-identifier and vendor-identifier collection, personalized advertising, and sharing with advertising partners are disabled.\n\nYou can change Share install attribution in Settings → Privacy & ads. Turning off either install attribution or usage analytics stops new AppsFlyer measurement. It does not delete information already received by AppsFlyer or reset its installation identifier. This choice is separate from crash reporting and advertising privacy choices.")
            }

            policySection("Ads and optional videos", text: "When advertising is enabled, Prism Roll uses Google Mobile Ads to show between-level ads and optional reward videos. Google states that its advertising SDK may process IP addresses and approximate location, device or app identifiers, ad views and interactions, crash information, and performance data for advertising, analytics, and service improvement. The exact processing depends on the advertising configuration and applicable choices.\n\nPrism Roll requests non-personalized Google ads, disables Google’s publisher first-party ID, and enables restricted data processing. These settings limit advertising personalization; the services still process the information described above to deliver and measure ads and operate the service.\n\nReward videos are optional. You can continue solo gameplay when ads are unavailable. No Ads removes between-level advertisements; videos for rewards remain available when you choose them.")

            policySection("Your ad privacy choices", text: "Google's User Messaging Platform manages applicable advertising privacy choices. Prism Roll checks whether Google allows ad requests without opening a form. If Google requires a choice, ads and reward videos stay off until you review the options in Settings → Privacy & ads → Manage ad privacy. You can revisit your choices there when available.\n\nYou can choose whether to watch reward videos, adjust available ad-privacy choices, and manage Apple's services through your device and Apple Account settings.")

            policySection("Purchases", text: "Apple processes payments for No Ads and coin packs through the App Store. Prism Roll reads verified StoreKit transactions to deliver purchases. The app does not receive your payment-card number.\n\nNo Ads can be restored through Settings and responds to entitlement revocation. Coin balances and delivered transaction identifiers are saved together on this device to prevent duplicate credits. Finished coin purchases cannot be restored after deleting the app or transferred to another device through Prism Roll. Purchases do not create a Prism Roll account or restore local game progress.")

            policySection("Optional crash reports", text: "Crash reporting is on by default. When it is on, Prism Roll sends crash stacks and selected save or purchase-delivery errors to our self-hosted GlitchTip service. Reports contain app and device versions and fixed operation and error categories. We remove exception messages, request details, installation identifiers, and analytics breadcrumbs. Reports do not include your name, email, Game Center identity, saved maze, receipt, or transaction identifier.\n\nYou can turn off Share saved and future crash reports in Settings → Privacy & ads, independently of usage analytics and advertising. This stops new error reports. Reports already queued for delivery may still be sent. Turning sharing back on can send locally saved crash reports. Reports are retained for up to 30 days. Prism Roll respects previous crash-reporting opt-outs and does not import saved Firebase reports.")

            policySection("Game Center", text: "If you sign in to Apple's Game Center, Prism Roll sends achievement progress and completed-maze scores to Apple. Your Game Center profile and scores may be visible to other players according to your Game Center settings. The app keeps a local report queue associated with your game-specific player identifier so saved progress can sync after a connection failure. Your first Game Center account on this installation can receive your existing local progress; switching accounts keeps their new earned progress separate.\n\nThe Apple Games app can open Classic, Time Rush, or the daily maze. Game Center does not back up or restore your maze saves, coins, or collection. You can continue playing solo while signed out and manage Game Center sign-in, your profile, and sharing through iOS Settings. Game Center identifiers and profile names are not sent to Google Analytics or GlitchTip.")

            Section("Provider privacy information") {
                policyLink("Game Center & Privacy", url: "https://www.apple.com/legal/privacy/data/en/game-center/")
                policyLink("GlitchTip", url: "https://glitchtip.com/")
                policyLink("Firebase Analytics data disclosure", url: "https://support.google.com/analytics/answer/10285841")
                policyLink("Google SDK data disclosure", url: "https://developers.google.com/admob/ios/privacy/data-disclosure")
                policyLink("Google privacy policy", url: "https://policies.google.com/privacy")
                if attribution.isAvailable {
                    policyLink("AppsFlyer services privacy policy", url: "https://www.appsflyer.com/legal/services-privacy-policy/")
                }
                policyLink("App Store & Privacy", url: "https://www.apple.com/legal/privacy/data/en/app-store/")
                Text("These providers describe retention, deletion, and account controls in these policies. Removing Prism Roll does not delete records those services maintain. Requests concerning their services can be directed through those resources. These links require an internet connection.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Support and privacy questions") {
                Text("If you email info@thoughtahead.com or privacy@thoughtahead.com, your address, message, and any attachments are shared with the recipient to address your request. Include only the details you want to share. You can use the privacy address to ask about a support conversation or request its deletion.\n\nOur support and privacy webpages contain no analytics scripts, advertising code, or contact forms. Provider links take you to websites governed by their own privacy policies.")
                    .textSelection(.enabled)
                policyLink("Contact support", url: "https://thoughtahead.com/prism-roll/support.html")
                policyLink("Online privacy policy", url: "https://thoughtahead.com/prism-roll/privacy.html")
                policyLink("Email privacy support", url: "mailto:privacy@thoughtahead.com")
            }
        }
        .tint(Palette.violet)
        .navigationTitle("Privacy policy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacyPolicyPage")
    }

    private func policySection(_ title: String, text: String) -> some View {
        Section(title) {
            Text(text).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func policyLink(_ title: String, url: String) -> some View {
        if let destination = URL(string: url) {
            Link(destination: destination) {
                Label(title, systemImage: "arrow.up.right.square")
            }
        }
    }
}
