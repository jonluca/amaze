import Foundation

struct InterstitialFrequencyPolicy {
    private var remaining = 8
    private var firstCompletion: Date?
    private var quietUntil = Date.distantPast

    mutating func completedLevel(at date: Date) -> Bool {
        let start = firstCompletion ?? date
        firstCompletion = start
        remaining = max(0, remaining - 1)
        return remaining == 0 && date.timeIntervalSince(start) >= 180 && date >= quietUntil
    }

    /// A voluntary ad must never shorten the eight-level launch grace period.
    mutating func presentedAd() { remaining = max(remaining, 4) }

    mutating func dismissedAd(at date: Date) {
        presentedAd()
        quietUntil = date.addingTimeInterval(90)
    }
}
