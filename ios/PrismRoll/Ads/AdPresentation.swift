import GoogleMobileAds

struct AdPresentation {
    enum Request {
        case rewarded(AdService.RewardedPlacement, reward: (() -> Void)?)
        case interstitial
    }

    let ad: any FullScreenPresentingAd
    var request: Request
    let dismiss: () -> Void
    var shown = false

    mutating func takeReward(for sender: RewardedAd) -> (() -> Void)? {
        guard ad === sender, case .rewarded(let placement, let reward) = request else { return nil }
        // Consume before calling client code, including on reentrant SDK callbacks.
        request = .rewarded(placement, reward: nil)
        return reward
    }
}
