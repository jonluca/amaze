/// Monotonic gameplay evidence suitable for Game Center achievements and scores.
struct GameCenterProgressSnapshot: Codable, Equatable, Sendable {
    let classicCompleted: Int
    let perfectCompleted: Int
    let limitedCompleted: Int
    let rushCompleted: Int
    let dailyCompleted: Int
    let mazeCoinsCollected: Int

    static let empty = Self()

    init(
        classicCompleted: Int = 0, perfectCompleted: Int = 0, limitedCompleted: Int = 0,
        rushCompleted: Int = 0, dailyCompleted: Int = 0, mazeCoinsCollected: Int = 0
    ) {
        self.classicCompleted = max(0, classicCompleted)
        self.perfectCompleted = max(0, perfectCompleted)
        self.limitedCompleted = max(0, limitedCompleted)
        self.rushCompleted = max(0, rushCompleted)
        self.dailyCompleted = max(0, dailyCompleted)
        self.mazeCoinsCollected = max(0, mazeCoinsCollected)
    }

    init(progress: ProgressData) {
        let classic = progress.completionCounts(in: .endless)
        let limited = progress.completionCounts(in: .challenge)
        let rush = progress.completionCounts(in: .timed)
        self.init(
            classicCompleted: classic.total, perfectCompleted: classic.perfect + limited.perfect + rush.perfect,
            limitedCompleted: limited.total, rushCompleted: rush.total,
            dailyCompleted: progress.completedDailyChallengeCount,
            mazeCoinsCollected: progress.collectedMazeCoinCount
        )
    }

    /// Apply one operation to corresponding counters without changing the saved schema.
    func combining(_ other: Self, using operation: (Int, Int) -> Int) -> Self {
        Self(
            classicCompleted: operation(classicCompleted, other.classicCompleted),
            perfectCompleted: operation(perfectCompleted, other.perfectCompleted),
            limitedCompleted: operation(limitedCompleted, other.limitedCompleted),
            rushCompleted: operation(rushCompleted, other.rushCompleted),
            dailyCompleted: operation(dailyCompleted, other.dailyCompleted),
            mazeCoinsCollected: operation(mazeCoinsCollected, other.mazeCoinsCollected)
        )
    }
}
