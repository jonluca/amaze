import Foundation

enum MilestoneChallenge: Identifiable, Sendable {
    enum Track: String, CaseIterable, Sendable {
        case levels, timeRush, coins
    }

    case tier(Track, UInt)
    case legacyBallCollector

    static func make(track: Track, tier: Int) -> Self {
        .tier(track, UInt(clamping: tier))
    }

    var id: String {
        switch self {
        case .legacyBallCollector: "skin-collector"
        case .tier(.levels, 0): "first-five"
        case .tier(.levels, 1): "twenty-five"
        case .tier(.timeRush, 0): "timed-ten"
        case let .tier(track, tier): "\(track.rawValue):\(tier)"
        }
    }

    var trackID: String {
        guard case let .tier(track, _) = self else { return "legacy-ball-collector" }
        return track.rawValue
    }

    var title: String { badge.title }
    var icon: String { badge.icon }
    private var badge: (title: String, icon: String) {
        switch self {
        case .tier(.levels, _): ("Maze Explorer", "map.fill")
        case .tier(.timeRush, _): ("Against the Clock", "timer")
        case .tier(.coins, _): ("Coin Collector", "circle.inset.filled")
        case .legacyBallCollector: ("Ball Collector", "paintpalette.fill")
        }
    }

    var subtitle: String {
        switch self {
        case .tier(.levels, _): target.map { "Finish \($0.formatted()) levels in any mode" } ?? "Keep finishing levels"
        case .tier(.timeRush, _): target.map { "Finish \($0.formatted()) Time Rush rounds" } ?? "Keep finishing Time Rush rounds"
        case .tier(.coins, _): target.map { "Collect \($0.formatted()) coins inside mazes" } ?? "Keep collecting coins inside mazes"
        case .legacyBallCollector: "Your collection of 4 balls earned a reward"
        }
    }

    /// The sequence 25, 50, 100 repeats at powers of ten until the counter overflows.
    var target: Int? {
        guard case let .tier(track, tier) = self else { return 4 }
        if tier == 0 { return track == .levels ? 5 : 10 }
        var amount = [25, 50, 100][Int((tier - 1) % 3)]
        for _ in 0..<((tier - 1) / 3) {
            guard amount <= Int.max / 10 else { return nil }
            amount *= 10
        }
        return amount
    }

    var reward: Int {
        switch self {
        case .legacyBallCollector: 150
        case .tier(.levels, 0): 75
        case .tier(.levels, 1): 200
        case let .tier(track, tier): min(5_000, (track == .coins ? 100 : 200) + Int(min(tier, 50)) * 100)
        }
    }

    func progress(in data: ProgressData) -> Int {
        let current = switch self {
        case .tier(.levels, _): data.completedLevels
        case .tier(.timeRush, _): data.completedLevelCount(in: .timed)
        case .tier(.coins, _): data.collectedMazeCoinCount
        case .legacyBallCollector: Set(data.ownedSkinIDs).count
        }
        return min(target ?? Int.max, max(0, current))
    }

    func isComplete(in data: ProgressData) -> Bool {
        target == progress(in: data)
    }
}
