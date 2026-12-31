import Combine
import GoogleMobileAds
import UIKit

@MainActor
final class AdService: NSObject, ObservableObject {
    enum RewardedPlacement: String {
        case gameplay
        case completionBonus = "completion_bonus"
        case coinShop = "coin_shop"
    }

    private enum AdFailure: String {
        case unavailable
        case presentationUnavailable = "presentation_unavailable"
        case presentationFailed = "presentation_failed"
    }

    private enum Event {
        case requested, shown, earned, dismissed, failed(AdFailure)
    }

    @Published private var activePresentation: AdPresentation?
    @Published private var distribution: AdConfiguration.Distribution?
    @Published private(set) var privacyForm: AdPrivacy.Form?
    @Published private(set) var privacyActivity: AdPrivacy.Activity?
    @Published private(set) var statusMessage = "Preparing optional ads…"
    @Published var interstitialsDisabled = false {
        didSet { if interstitialsDisabled { interstitial.invalidate() } }
    }

    @Published private var rewarded: AdInventory<RewardedAd> = .empty {
        didSet {
            switch rewarded {
            case .ready: statusMessage = "Optional reward videos are ready."
            case .failed: statusMessage = "No bonus ad is available right now. Keep playing."
            case .empty, .loading: break
            }
        }
    }

    private var interstitial: AdInventory<InterstitialAd> = .empty
    private var frequency = InterstitialFrequencyPolicy()
    private var consentRetryAt = Date.distantPast
    private var didUpdateConsent = false
    private var didStartSDK = false
    private let checkDistribution: () async -> AdConfiguration.Distribution
    private let configuration: AdConfiguration?
    private let privacy: AdPrivacy
    private let now: () -> Date
    private let analytics: any AnalyticsRecording

    init(configuration: AdConfiguration? = .current, now: @escaping () -> Date = Date.init,
         analytics: (any AnalyticsRecording)? = nil, privacy: AdPrivacy = .google,
         checkDistribution: @escaping () async -> AdConfiguration.Distribution = AdConfiguration.distribution) {
        self.configuration = configuration
        self.checkDistribution = checkDistribution
        self.privacy = privacy
        self.now = now
        self.analytics = analytics ?? AnalyticsService.shared
        super.init()
    }

    var isUpdatingConsent: Bool { privacyActivity == .refreshing }
    var isPrivacyFormPresenting: Bool { privacyActivity == .presenting }
    var isPresenting: Bool { activePresentation != nil }
    var isBusy: Bool { isPresenting || isPrivacyFormPresenting }
    var allowsAdvertising: Bool { distribution == .appStore }
    var instantRewards: Bool { distribution == .testFlight }
    var canOfferReward: Bool { instantRewards || canShowRewarded }
    var canShowRewarded: Bool { rewardedAvailability == .ready }

    var rewardedAvailability: RewardedAdAvailability {
        guard configuration != nil, !isBusy else { return .unavailable }
        guard allowsAdvertising else { return distribution == nil ? .loading : .unavailable }
        if case .loading = rewarded { return .loading }
        if rewarded.ad(at: now()) != nil, canRequestAds { return .ready }
        return isUpdatingConsent ? .loading : .unavailable
    }

    private var canRequestAds: Bool {
        allowsAdvertising && !isPrivacyFormPresenting && privacy.currentForm() != .consent && privacy.canRequestAds()
    }

    func setSoundEnabled(_ enabled: Bool) {
        MobileAds.shared.isApplicationMuted = !enabled
    }

    /// Refresh UMP once per launch, retrying failures on later foreground or level changes.
    func prepare() {
        guard !instantRewards, privacyActivity == nil, !isPresenting else { return }
        if didUpdateConsent { return startAdsIfAllowed() }
        guard now() >= consentRetryAt else { return }
        privacyActivity = .refreshing
        Task {
            defer {
                if !didUpdateConsent { consentRetryAt = now().addingTimeInterval(AdConfiguration.retryDelay) }
                privacyActivity = nil
            }
            if !allowsAdvertising { distribution = await checkDistribution() }
            guard allowsAdvertising else { return }
            guard configuration != nil else {
                statusMessage = "Ads are not configured. Enjoy uninterrupted play."
                return
            }
            // UMP can retain a valid prior choice even when the network refresh fails.
            didUpdateConsent = (try? await privacy.refresh()) != nil
            startAdsIfAllowed()
        }
    }

    /// Only the player's Manage ad privacy action in Settings opens a Google form.
    func presentPrivacyOptions() {
        guard let privacyForm, !isPresenting, privacyActivity == nil else { return }
        privacyActivity = .presenting
        invalidateAds()
        Task {
            let success = (try? await privacy.present(privacyForm)) != nil
            privacyActivity = nil
            startAdsIfAllowed()
            if !success { statusMessage = "Privacy options could not open. Please try again later." }
        }
    }

    private func invalidateAds() {
        rewarded.invalidate()
        interstitial.invalidate()
    }

    private func startAdsIfAllowed() {
        privacyForm = privacy.currentForm()
        guard let configuration, canRequestAds else {
            invalidateAds()
            statusMessage = privacyForm == .consent
                ? "Ads and reward videos are off until you review your ad privacy choices."
                : "Ads are off. You can keep playing."
            return
        }
        if !didStartSDK {
            AdConfiguration.configurePrivacy()
            didStartSDK = true
            MobileAds.shared.start()
        }
        load(\.rewarded) {
            let ad = try await RewardedAd.load(with: configuration.rewardedUnitID, request: AdConfiguration.makeRequest())
            ad.paidEventHandler = self.makePaidEventHandler(.rewarded)
            return ad
        }
        guard !interstitialsDisabled else { return }
        load(\.interstitial) {
            let ad = try await InterstitialAd.load(with: configuration.interstitialUnitID, request: AdConfiguration.makeRequest())
            ad.paidEventHandler = self.makePaidEventHandler(.interstitial)
            return ad
        }
    }

    private func load<Ad: FullScreenPresentingAd>(_ slot: ReferenceWritableKeyPath<AdService, AdInventory<Ad>>,
                                                 fetch: @escaping @MainActor () async throws -> Ad) {
        guard self[keyPath: slot].canLoad(at: now()) else { return }
        self[keyPath: slot] = .loading(Task {
            guard !Task.isCancelled else { return }
            let ad = try? await fetch()
            // An invalidated task must never overwrite its replacement, even on failure.
            guard !Task.isCancelled else { return }
            guard canRequestAds else { return invalidateAds() }
            guard let ad else {
                self[keyPath: slot] = .failed(at: now())
                return
            }
            ad.fullScreenContentDelegate = self
            self[keyPath: slot] = .ready(ad, loadedAt: now())
        })
    }

    func requestReward(placement: RewardedPlacement = .gameplay,
                       onReward: @escaping GameplayReward.Grant, onDismiss: @escaping () -> Void) {
        switch distribution {
        case .testFlight:
            onReward(.testFlight)
            onDismiss()
        case .appStore:
            presentRewarded(placement: placement, onReward: { onReward(.video) }, onDismiss: onDismiss)
        case .unknown, nil:
            onDismiss()
        }
    }

    func presentRewarded(placement: RewardedPlacement = .gameplay,
                         onReward: @escaping () -> Void, onDismiss: @escaping () -> Void = {}) {
        guard distribution == nil || allowsAdvertising else { return onDismiss() }
        present(.rewarded(placement, reward: onReward), onDismiss: onDismiss)
    }

    func presentInterstitial(onDismiss: @escaping () -> Void) {
        guard allowsAdvertising, configuration != nil, !interstitialsDisabled, !isPresenting else { return onDismiss() }
        // Suppressed ads never count as requests or wait for inventory.
        guard frequency.completedLevel(at: now()) else {
            onDismiss()
            return prepare()
        }
        present(.interstitial, onDismiss: onDismiss)
    }

    private func present(_ request: AdPresentation.Request, onDismiss: @escaping () -> Void) {
        func fail(_ reason: AdFailure) {
            if case .rewarded = request {
                statusMessage = reason == .unavailable
                    ? "No video is available right now. You can keep playing."
                    : "The video could not open. You can keep playing."
            }
            record(.failed(reason), for: request)
            onDismiss()
            prepare()
        }

        func begin(_ ad: any FullScreenPresentingAd) {
            activePresentation = AdPresentation(ad: ad, request: request, dismiss: onDismiss)
            frequency.presentedAd()
        }

        record(.requested, for: request)
        guard configuration != nil, !isPresenting, canRequestAds else { return fail(.unavailable) }
        do {
            switch request {
            case .rewarded:
                guard let ad = rewarded.ad(at: now()) else { return fail(.unavailable) }
                rewarded = .empty
                try ad.canPresent(from: nil)
                begin(ad)
                ad.present(from: nil) { [weak self, weak ad] in
                    guard let self, let ad, let active = self.activePresentation,
                          let reward = self.activePresentation?.takeReward(for: ad) else { return }
                    self.record(.earned, for: active.request)
                    reward()
                }
            case .interstitial:
                guard let ad = interstitial.ad(at: now()) else { return fail(.unavailable) }
                interstitial = .empty
                try ad.canPresent(from: nil)
                begin(ad)
                ad.present(from: nil)
            }
        } catch {
            fail(.presentationUnavailable)
        }
    }

    func recordPresentationShown(_ ad: any FullScreenPresentingAd) {
        guard let active = activePresentation, active.ad === ad, !active.shown else { return }
        activePresentation?.shown = true
        record(.shown, for: active.request)
    }

    func finishPresentation(_ ad: any FullScreenPresentingAd, failed: Bool) {
        guard let active = activePresentation, active.ad === ad else { return }
        activePresentation = nil
        record(failed ? .failed(.presentationFailed) : .dismissed, for: active.request)
        if !failed { frequency.dismissedAd(at: now()) }
        statusMessage = failed ? "The ad could not open. You can keep playing." : "Optional bonus ads"
        active.dismiss()
        prepare()
    }

    private func record(_ event: Event, for request: AdPresentation.Request) {
        var parameters: [String: AnalyticsValue] = switch request {
        case .rewarded(let placement, _): ["ad_format": .text(PaidAdFormat.rewarded.rawValue), "placement": .text(placement.rawValue)]
        case .interstitial: ["ad_format": .text(PaidAdFormat.interstitial.rawValue), "placement": .text("level_transition")]
        }
        let name: String
        switch event {
        case .requested: name = "ad_requested"
        case .shown: name = "ad_shown"
        case .earned: name = "ad_reward_earned"
        case .dismissed: name = "ad_dismissed"
        case .failed(let reason):
            name = "ad_failed"
            parameters["reason"] = .text(reason.rawValue)
        }
        analytics.record(name, parameters: parameters)
    }

    func makePaidEventHandler(_ format: PaidAdFormat) -> @Sendable (AdValue) -> Void {
        var pending: (any AnalyticsRecording)? = analytics
        let takeReceipt: @MainActor @Sendable () -> (any AnalyticsRecording)? = {
            // Consume even when consent or validation drops the first receipt.
            defer { pending = nil }
            return pending
        }
        return { adValue in
            let occurredAt = ContinuousClock.now
            let value = adValue.value.doubleValue
            let currency = adValue.currencyCode
            let precision = adValue.precision.rawValue
            // The SDK callback can run off-main. Only send the receipt fields to the owner.
            DispatchQueue.main.async {
                takeReceipt()?.recordAdRevenue(value: value, currency: currency, precision: precision,
                                               format: format, occurredAt: occurredAt)
            }
        }
    }
}
