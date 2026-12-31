import SwiftUI

/// Successful solo runs advance directly. Only failures and duels need a result card.
struct CompletionView: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var ads: AdService
    @EnvironmentObject private var duel: DuelService

    var body: some View {
        VStack(spacing: 15) {
            if store.isDuel {
                let result = duelResult
                summary(result.title, message: "HEAD TO HEAD", icon: "flag.checkered")
                Text(result.message).font(.subheadline).foregroundStyle(Palette.cyan)
                primary("Back to play") { duel.cancel(); store.endSpecialSession() }
            } else {
                let reward: GameplayReward = store.timeExpired ? .extraTime : .extraMoves
                summary(store.timeExpired ? "Out of time." : "Out of moves.", message: retryMessage, icon: reward.button.icon)
                RewardButton(kind: reward, continuing: true)
                primary(store.isTimeRush ? "Restart round" : "Try again", action: store.replay)
                    .accessibilityIdentifier("retryLevel")
                Text(store.isTimeRush ? "Restart all \(store.timeRushMazeCount) mazes with a fresh clock, free." : "Retrying is always free.")
                    .font(.footnote).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder
    private func summary(_ title: String, message: String, icon: String) -> some View {
        let color = store.run.isComplete ? Palette.gold : Palette.accent
        ZStack {
            Circle().fill(color.opacity(0.10)).frame(width: 70, height: 70)
            Image(systemName: icon)
                .font(.system(size: 33, weight: .medium)).foregroundStyle(color)
                .shadow(color: Palette.gold.opacity(0.20), radius: 15)
        }
        VStack(spacing: 7) {
            Text(title).font(.system(.title, design: .rounded, weight: .heavy))
                .accessibilityIdentifier("completionTitle")
            Text(message).font(.subheadline).foregroundStyle(Palette.secondary)
        }
        .multilineTextAlignment(.center)
    }

    private var duelResult: (title: String, message: String) {
        switch duel.didWin {
        case nil: ("Maze painted!", "Waiting for the match result…")
        case true?: ("You won!", "You painted the maze first.")
        case false?: ("Good race.", "A new opponent. A fresh chance.")
        }
    }

    private var retryMessage: String {
        if store.isTimeRush {
            let progress = "\(store.timeRushMazesCompleted) of \(store.timeRushMazeCount) mazes painted."
            return ads.canOfferReward ? "\(progress) Add time to keep your place in the round." : progress
        }
        guard !store.isDaily, ads.canOfferReward else { return "A different route could be the one." }
        return ads.instantRewards ? "Add moves to keep your painted paths." : "Keep your painted paths with a bonus video."
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .tint(Palette.violet)
            .foregroundStyle(Palette.background)
            .font(.headline)
            .controlSize(.large)
            .disabled(ads.isPresenting || store.isRewardPending)
    }
}
