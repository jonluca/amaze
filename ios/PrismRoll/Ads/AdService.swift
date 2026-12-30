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

    /// One latch per single-use full-screen ad; no identifiers or receipt history persist.
    @MainActor
    private final class PaidEventReceipt {
        let analytics: any AnalyticsRecording
        let format: String
        private var consumed = false

        init(analytics: any AnalyticsRecording, rewarded: Bool) {
            self.analytics = analytics
            format = rewarded ? "rewarded" : "interstitial"
        }

        func record(value: Double, currency: String, precision: Int, occurredAt: ContinuousClock.Instant) {
            guard !consumed else { return }
            // Consume even if consent/validation drops it; later opt-in must not replay it.
            consumed = true
            analytics.recordAdRevenue(value: value, currency: currency, precision: precision,
                                      format: format, occurredAt: occurredAt)
        }
    }

    @Published private(set) var rewardedAvailability: RewardedAdAvailability = .loading
    @Published private var activePresentation: AdPresentation?
    @Published private(set) var privacyForm: AdPrivacy.Form?
    @Published private(set) var statusMessage = "Preparing optional ads…"
    @Published private(set) var isPrivacyFormPresenting = false
    @Published private(set) var isUpdatingConsent = false
    @Published var interstitialsDisabled = false {
        didSet {
            if interstitialsDisabled {
                interstitialAd = nil
                interstitialTask?.cancel()
            }
        }
    }

    @Published private var distribution: AdConfiguration.Distribution?
    private let checkDistribution: () async -> AdConfiguration.Distribution
    private let configuration: AdConfiguration?
    private let privacy: AdPrivacy
    private let now: () -> Date
    private let analytics: any AnalyticsRecording
    private var consentTask: Task<Void, Never>?
    private var rewardedTask: Task<Void, Never>?
    private var interstitialTask: Task<Void, Never>?
    private var didUpdateConsent = false
    private var didStartSDK = false
    private var consentRevision = 0
    private var consentRetry = AdLoadRetryPolicy()
    private var rewardedRetry = AdLoadRetryPolicy()
    private var interstitialRetry = AdLoadRetryPolicy()
    private var rewardedAd: LoadedAd<RewardedAd>?
    private var interstitialAd: LoadedAd<InterstitialAd>?
    private var activeRewardedPlacement: RewardedPlacement = .gameplay
    private var recordedPresentationShown = false
    private var frequency = InterstitialFrequencyPolicy()

    init(configuration: AdConfiguration? = .current, now: @escaping () -> Date = Date.init,
         analytics: (any AnalyticsRecording)? = nil, privacy: AdPrivacy = .google,
         checkDistribution: @escaping () async -> AdConfiguration.Distribution = AdConfiguration.distribution) {
        self.configuration = configuration
        self.checkDistribution = checkDistribution
        self.privacy = privacy
        self.now = now
        self.analytics = analytics ?? AnalyticsService.shared
        super.init()
        if configuration == nil { rewardedAvailability = .unavailable }
    }

    var isPresenting: Bool { activePresentation != nil }
    var allowsAdvertising: Bool { distribution == .appStore }
    var instantRewards: Bool { distribution == .testFlight }
    var canOfferReward: Bool { instantRewards || canShowRewarded }
    var canShowRewarded: Bool { rewardedAvailability == .ready && rewardedAd?.isFresh(at: now()) == true }

    private var canRequestAds: Bool {
        allowsAdvertising && !isPrivacyFormPresenting && privacy.currentForm() != .consent && privacy.canRequestAds()
    }

    func setSoundEnabled(_ enabled: Bool) {
        MobileAds.shared.isApplicationMuted = !enabled
    }

    /// Call after the root view is visible, on foreground, and after level transitions.
    /// UMP is refreshed once per launch; failed requests can retry on a later call.
    func prepare() {
        guard !instantRewards, !isPrivacyFormPresenting, !isPresenting else { return }
        discardExpiredAds()
        if didUpdateConsent {
            startAdsIfAllowed()
            return
        }
        guard consentTask == nil, consentRetry.canAttempt(at: now()) else { return }
        isUpdatingConsent = true
        consentTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !didUpdateConsent { consentRetry.failed(at: now()) }
                consentTask = nil
                isUpdatingConsent = false
                updateRewardedAvailability()
            }
            if !allowsAdvertising {
                distribution = await checkDistribution()
            }
            guard allowsAdvertising else { return }
            guard configuration != nil else {
                statusMessage = "Ads are not configured. Enjoy uninterrupted play."
                return
            }
            do {
                try await privacy.refresh()
                didUpdateConsent = true
            } catch {
                // UMP may retain a valid prior choice after a transient network error.
                didUpdateConsent = false
            }
            privacyForm = privacy.currentForm()
            startAdsIfAllowed()
        }
        updateRewardedAvailability()
    }

    /// TestFlight uses the same reward and cleanup callbacks without a video or ad analytics.
    func requestReward(placement: RewardedPlacement = .gameplay,
                       onReward: @escaping (_ source: String) -> Void, onDismiss: @escaping () -> Void) {
        if instantRewards {
            onReward("testflight")
            onDismiss()
            return
        }
        guard allowsAdvertising else { onDismiss(); return }
        presentRewarded(placement: placement, onReward: { onReward("rewarded_video") }, onDismiss: onDismiss)
    }

    /// The callback runs only when Google's SDK reports the reward as earned.
    func presentRewarded(placement: RewardedPlacement = .gameplay,
                         onReward: @escaping () -> Void, onDismiss: @escaping () -> Void = {}) {
        guard distribution == nil || allowsAdvertising else {
            onDismiss()
            return
        }
        recordAdEvent("ad_requested", rewarded: true, placement: placement)
        discardExpiredAds()
        guard configuration != nil, !isPresenting, canRequestAds,
              let loaded = rewardedAd else {
            statusMessage = "No video is available right now. You can keep playing."
            recordAdEvent("ad_failed", rewarded: true, placement: placement, failure: .unavailable)
            onDismiss()
            prepare()
            return
        }
        do {
            try loaded.ad.canPresent(from: nil)
        } catch {
            rewardedAd = nil
            updateRewardedAvailability()
            statusMessage = "The video could not open. You can keep playing."
            recordAdEvent("ad_failed", rewarded: true, placement: placement, failure: .presentationUnavailable)
            onDismiss()
            prepare()
            return
        }
        rewardedAd = nil
        activeRewardedPlacement = placement
        beginPresentation(.rewarded(loaded.ad, reward: onReward, dismiss: onDismiss))
        loaded.ad.present(from: nil) { [weak self, weak ad = loaded.ad] in
            guard let ad else { return }
            self?.grantEarnedReward(for: ad)
        }
    }

    /// Invoke exactly once when a completed level advances automatically.
    /// Session grace comes first, then four completions and 90 seconds after an ad.
    /// Unavailable ads never delay the next level or appear when loading finishes later.
    func presentInterstitial(onDismiss: @escaping () -> Void) {
        guard allowsAdvertising, configuration != nil, !interstitialsDisabled, !isPresenting else {
            onDismiss()
            return
        }
        let isEligible = frequency.completedLevel(at: now())
        discardExpiredAds()
        // Frequency suppression and No Ads are not failed ad requests.
        if isEligible { recordAdEvent("ad_requested", rewarded: false) }
        guard isEligible, canRequestAds,
              let loaded = interstitialAd else {
            if isEligible { recordAdEvent("ad_failed", rewarded: false, failure: .unavailable) }
            onDismiss()
            prepare()
            return
        }
        do {
            try loaded.ad.canPresent(from: nil)
        } catch {
            interstitialAd = nil
            recordAdEvent("ad_failed", rewarded: false, failure: .presentationUnavailable)
            onDismiss()
            prepare()
            return
        }
        interstitialAd = nil
        beginPresentation(.interstitial(loaded.ad, dismiss: onDismiss))
        loaded.ad.present(from: nil)
    }

    private func beginPresentation(_ presentation: AdPresentation) {
        activePresentation = presentation
        recordedPresentationShown = false
        frequency.presentedAd()
        updateRewardedAvailability()
    }

    /// Only the player's Manage ad privacy action in Settings opens a Google form.
    func presentPrivacyOptions() {
        guard let privacyForm, !isPresenting, !isPrivacyFormPresenting,
              consentTask == nil else { return }
        isPrivacyFormPresenting = true
        invalidateLoadedAds()
        consentTask = Task { [weak self] in
            guard let self else { return }
            defer { consentTask = nil; updateRewardedAvailability() }
            do {
                try await privacy.present(privacyForm)
            } catch {
                finishPrivacyForm()
                statusMessage = "Privacy options could not open. Please try again later."
                return
            }
            finishPrivacyForm()
        }
    }

    private func finishPrivacyForm() {
        isPrivacyFormPresenting = false
        privacyForm = privacy.currentForm()
        startAdsIfAllowed()
    }

    func recordPresentationShown(_ ad: any FullScreenPresentingAd) {
        guard let presentation = activePresentation, presentation.ad === ad,
              !recordedPresentationShown else { return }
        recordedPresentationShown = true
        recordPresentationEvent("ad_shown", presentation: presentation)
    }

    func makePaidEventHandler(rewarded: Bool) -> GADPaidEventHandler {
        let receipt = PaidEventReceipt(analytics: analytics, rewarded: rewarded)
        return { adValue in
            // Capture SDK values at receipt; never hold the ad object or read its response IDs.
            let occurredAt = ContinuousClock.now
            let value = adValue.value.doubleValue
            let currency = adValue.currencyCode
            let precision = adValue.precision.rawValue
            // The SDK callback type has no actor contract. Cross into the owner once.
            DispatchQueue.main.async {
                receipt.record(value: value, currency: currency, precision: precision, occurredAt: occurredAt)
            }
        }
    }

    func finishPresentation(_ ad: any FullScreenPresentingAd, failed: Bool) {
        guard let presentation = activePresentation, presentation.ad === ad else { return }
        activePresentation = nil
        recordPresentationEvent(failed ? "ad_failed" : "ad_dismissed", presentation: presentation,
                                failure: failed ? .presentationFailed : nil)
        if !failed { frequency.dismissedAd(at: now()) }
        statusMessage = failed ? "The ad could not open. You can keep playing." : "Optional bonus ads"
        switch presentation {
        case .interstitial(_, let dismiss), .rewarded(_, _, let dismiss): dismiss()
        }
        prepare()
    }

    private func grantEarnedReward(for rewarded: RewardedAd) {
        guard case .rewarded(let ad, let reward, let dismiss) = activePresentation,
              ad === rewarded, let reward else { return }
        // Consume the callback before invoking client code, so a repeated SDK event is harmless.
        activePresentation = .rewarded(ad, reward: nil, dismiss: dismiss)
        recordAdEvent("ad_reward_earned", rewarded: true, placement: activeRewardedPlacement)
        reward()
    }

    private func recordPresentationEvent(_ name: String, presentation: AdPresentation, failure: AdFailure? = nil) {
        switch presentation {
        case .rewarded:
            recordAdEvent(name, rewarded: true, placement: activeRewardedPlacement, failure: failure)
        case .interstitial:
            recordAdEvent(name, rewarded: false, failure: failure)
        }
    }

    private func recordAdEvent(_ name: String, rewarded: Bool, placement: RewardedPlacement = .gameplay,
                               failure: AdFailure? = nil) {
        var parameters: [String: Any] = [
            "ad_format": rewarded ? "rewarded" : "interstitial",
            "placement": rewarded ? placement.rawValue : "level_transition"
        ]
        if let failure { parameters["reason"] = failure.rawValue }
        analytics.record(name, parameters: parameters)
    }

    private func startAdsIfAllowed() {
        guard canRequestAds else {
            invalidateLoadedAds()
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
        loadRewarded()
        loadInterstitial()
    }

    private func loadRewarded() {
        guard let configuration, rewardedAd == nil, rewardedTask == nil,
              rewardedRetry.canAttempt(at: now()), canRequestAds else { return }
        let revision = consentRevision
        rewardedTask = Task { [weak self] in
            guard let self else { return }
            defer {
                rewardedTask = nil
                if revision != consentRevision, canRequestAds {
                    loadRewarded()
                }
                updateRewardedAvailability()
            }
            do {
                let ad = try await RewardedAd.load(with: configuration.rewardedUnitID, request: AdConfiguration.makeRequest())
                guard !Task.isCancelled, revision == consentRevision,
                      canRequestAds else { return }
                ad.fullScreenContentDelegate = self
                ad.paidEventHandler = makePaidEventHandler(rewarded: true)
                rewardedAd = LoadedAd(ad: ad, loadedAt: now())
                rewardedRetry.succeeded()
                statusMessage = "Optional reward videos are ready."
            } catch {
                guard !Task.isCancelled, revision == consentRevision else { return }
                rewardedRetry.failed(at: now())
                statusMessage = "No bonus ad is available right now. Keep playing."
            }
        }
        updateRewardedAvailability()
    }

    private func loadInterstitial() {
        guard !interstitialsDisabled, let configuration, interstitialAd == nil, interstitialTask == nil,
              interstitialRetry.canAttempt(at: now()), canRequestAds else { return }
        let revision = consentRevision
        interstitialTask = Task { [weak self] in
            guard let self else { return }
            defer {
                interstitialTask = nil
                if revision != consentRevision, canRequestAds {
                    loadInterstitial()
                }
            }
            do {
                let ad = try await InterstitialAd.load(with: configuration.interstitialUnitID, request: AdConfiguration.makeRequest())
                guard !Task.isCancelled, !interstitialsDisabled, revision == consentRevision,
                      canRequestAds else { return }
                ad.fullScreenContentDelegate = self
                ad.paidEventHandler = makePaidEventHandler(rewarded: false)
                interstitialAd = LoadedAd(ad: ad, loadedAt: now())
                interstitialRetry.succeeded()
            } catch {
                guard !Task.isCancelled, revision == consentRevision else { return }
                interstitialRetry.failed(at: now())
            }
        }
    }

    private func discardExpiredAds() {
        if rewardedAd?.isFresh(at: now()) == false { rewardedAd = nil }
        if interstitialAd?.isFresh(at: now()) == false { interstitialAd = nil }
        updateRewardedAvailability()
    }

    private func invalidateLoadedAds() {
        consentRevision += 1
        rewardedAd = nil
        interstitialAd = nil
        updateRewardedAvailability()
        rewardedTask?.cancel()
        interstitialTask?.cancel()
        // Tasks clear their own handles on completion; their results are revision-checked.
    }

    private func updateRewardedAvailability() {
        let availability: RewardedAdAvailability
        if !allowsAdvertising || configuration == nil || isPresenting || isPrivacyFormPresenting {
            availability = .unavailable
        } else if rewardedAd?.isFresh(at: now()) == true && canRequestAds {
            availability = .ready
        } else if rewardedTask != nil || consentTask != nil {
            availability = .loading
        } else {
            availability = .unavailable
        }
        if rewardedAvailability != availability { rewardedAvailability = availability }
    }
}
