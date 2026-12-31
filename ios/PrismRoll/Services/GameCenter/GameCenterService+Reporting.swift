@preconcurrency import GameKit

extension GameCenterService {
    func beginSynchronization() {
        guard !isSyncing, let player, ledger.accounts[player.id] != nil else { return }
        reporting = Task { [weak self] in await self?.synchronize(player.id) }
    }

    private func synchronize(_ id: String) async {
        // Switching accounts cancels this batch, even if the same account signs back in.
        func current() -> Bool { !Task.isCancelled && currentPlayerID == id }
        defer { if !Task.isCancelled { reporting = nil } }
        guard current() else { return }
        if player?.achievements == .deferred, let achievements = try? await GKAchievement.loadAchievements() {
            guard current() else { return }
            let percentages = Dictionary(achievements.map { ($0.identifier, $0.percentComplete) }, uniquingKeysWith: max)
            ledger.mergeRemoteAchievements(percentages, playerID: id)
            player?.achievements = .withBanners
        }

        // A missing achievement baseline still allows leaderboard uploads.
        guard let player else { return }
        var failed: Set<String> = []
        while current(), let operation = ledger.nextOperation(playerID: id, achievements: player.achievements,
            excludingResources: failed) {
            do {
                try await report(operation)
                guard current() else { return }
                ledger.acknowledge(operation, playerID: id)
            } catch {
                failed.insert(operation.resourceKey)
            }
        }
        guard current() else { return }
        status = ledger.nextOperation(playerID: id, achievements: .silent) == nil
            ? "Achievements and scores are up to date."
            : "Your progress is saved. Game Center will sync when you reconnect."
    }

    private func report(_ operation: GameCenterReportOperation) async throws {
        switch operation {
        case let .achievement(id, percent, showBanner):
            let achievement = GKAchievement(identifier: id)
            achievement.percentComplete = percent
            achievement.showsCompletionBanner = showBanner
            try await GKAchievement.report([achievement])
        case let .leaderboard(id, score):
            try await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [id])
        }
    }
}
