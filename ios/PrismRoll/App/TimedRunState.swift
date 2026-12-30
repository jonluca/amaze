import Foundation

struct TimedRunState: Codable, Equatable {
    var remainingSeconds: TimeInterval
    var hasStarted = false
    var rewardedExtensions = 0

    var displaySeconds: Int {
        remainingSeconds > 0 ? Int(exactly: remainingSeconds.rounded(.up)) ?? Int.max : 0
    }

    mutating func consume(_ seconds: TimeInterval) {
        guard hasStarted, seconds.isFinite, seconds > 0 else { return }
        remainingSeconds = max(0, remainingSeconds - seconds)
    }

    mutating func extend(by seconds: TimeInterval) {
        let extended = remainingSeconds + seconds
        guard seconds > 0, extended.isFinite, rewardedExtensions < Int.max else { return }
        remainingSeconds = extended
        rewardedExtensions += 1
    }
}
