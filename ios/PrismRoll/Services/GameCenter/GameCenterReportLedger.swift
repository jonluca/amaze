/// A durable high-water queue. Taking an operation never removes it: only an
/// acknowledgement does, and it acknowledges exactly the value that was sent.
struct GameCenterReportLedger: Codable, Equatable {
    private(set) var accounts: [String: GameCenterAccountProgress] = [:]
    private(set) var lastPlayerID: String?
    private(set) var lastObservedSnapshot: GameCenterProgressSnapshot?

    mutating func activate(playerID: String, snapshot: GameCenterProgressSnapshot, allowBanners: Bool = false) {
        if lastPlayerID == playerID, accounts[playerID] != nil {
            observe(snapshot, playerID: playerID, allowBanners: allowBanners)
            return
        }
        // Only the first player adopts existing solo progress. Other accounts
        // start earning from today's baseline, including on a return visit.
        if accounts[playerID] == nil {
            accounts[playerID] = GameCenterAccountProgress(progress: accounts.isEmpty ? snapshot : .empty)
        }
        lastPlayerID = playerID
        lastObservedSnapshot = snapshot
    }

    mutating func observe(_ snapshot: GameCenterProgressSnapshot, playerID: String, allowBanners: Bool) {
        guard lastPlayerID == playerID, var account = accounts[playerID], let previous = lastObservedSnapshot else { return }
        // A restored save can decrease individual counts. Only credit new highs.
        let highWater = previous.combining(snapshot, using: max)
        guard highWater != previous else { return }
        let gains = highWater.combining(previous) { $0 - max(0, $1) }
        let updated = account.progress.combining(gains) { earned, gain in
            let sum = earned.addingReportingOverflow(gain)
            return sum.overflow ? Int.max : sum.partialValue
        }
        if allowBanners {
            for achievement in GameCenterAchievement.allCases
            where achievement.percentComplete(in: account.progress) < 100
                && achievement.percentComplete(in: updated) >= 100
                && (account.reportedAchievements[achievement.id] ?? 0) < 100 {
                account.bannerEligibleAchievements.insert(achievement.id)
            }
        }
        account.progress = updated
        accounts[playerID] = account
        lastObservedSnapshot = highWater
    }

    mutating func mergeRemoteAchievements(_ percentages: [String: Double], playerID: String) {
        for (id, percent) in percentages where percent.isFinite {
            acknowledge(.achievement(id: id, percent: min(100, max(0, percent)), showBanner: false), playerID: playerID)
        }
    }

    enum Achievements { case deferred, silent, withBanners }

    func nextOperation(playerID: String, achievements: Achievements = .withBanners,
                       excludingResources: Set<String> = []) -> GameCenterReportOperation? {
        guard let account = accounts[playerID] else { return nil }
        for achievement in GameCenterAchievement.allCases where achievements != .deferred
            && !excludingResources.contains(achievement.id) {
            let percent = achievement.percentComplete(in: account.progress)
            guard percent > account.reportedAchievements[achievement.id, default: 0] else { continue }
            return .achievement(id: achievement.id, percent: percent,
                showBanner: achievements == .withBanners && account.bannerEligibleAchievements.contains(achievement.id))
        }
        for leaderboard in GameCenterLeaderboard.allCases where !excludingResources.contains(leaderboard.id) {
            let score = leaderboard.score(in: account.progress)
            guard score > account.reportedScores[leaderboard.id, default: 0] else { continue }
            return .leaderboard(id: leaderboard.id, score: score)
        }
        return nil
    }

    mutating func acknowledge(_ operation: GameCenterReportOperation, playerID: String) {
        switch operation {
        case let .achievement(id, percent, _):
            accounts[playerID]?.reportedAchievements.merge([id: percent], uniquingKeysWith: max)
            if percent >= 100 { accounts[playerID]?.bannerEligibleAchievements.remove(id) }
        case let .leaderboard(id, score):
            accounts[playerID]?.reportedScores.merge([id: score], uniquingKeysWith: max)
        }
    }
}
