import SwiftUI

struct ChallengesView: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var dayWidth: CGFloat = 44
    var onSharePresentationChanged: (Bool) -> Void = { _ in }
    var onShowGameCenter: () -> Void = {}
    let onPlay: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if dynamicTypeSize.isAccessibilitySize { gameCenter }
                dailyRewards
                dailyMaze
                if !dynamicTypeSize.isAccessibilitySize { gameCenter }
                heading("Milestones").padding(.top, 4)
                ForEach(store.progress.currentMilestones) { milestone in
                    milestoneRow(milestone)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var dailyRewards: some View {
        let streak = store.currentStreak
        let reward = store.dailyReward
        let available = reward > 0
        return VStack(spacing: 14) {
            rowLayout {
                heading("Daily rewards")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(streak == 1 ? "1 day" : "\(streak) days", systemImage: "flame.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(Palette.accent)
                    .accessibilityLabel("Current streak, \(streak) \(streak == 1 ? "day" : "days")")
            }
            if dynamicTypeSize >= .xxLarge {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: dayWidth))]) {
                    rewardDays(streak: streak, available: available)
                }
            } else {
                HStack(spacing: 5) {
                    rewardDays(streak: streak, available: available)
                }
            }
            Button(action: store.claimDaily) {
                Label(available ? "Claim \(reward) coins" : "Claimed · Come back tomorrow",
                      systemImage: available ? "gift.fill" : "checkmark.circle.fill")
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(available ? Palette.background : Palette.cyan)
                    .background(available ? Palette.violet : Palette.cyan.opacity(0.1), in: actionShape)
            }
            .buttonStyle(CardButtonStyle())
            .disabled(!available)
            .accessibilityIdentifier("claimDaily")
        }
        .padding(16)
        .background(panel)
    }

    private func rewardDays(streak: Int, available: Bool) -> some View {
        let rewards = ProgressData.dailyRewards
        return ForEach(rewards.indices, id: \.self) { index in
            let day = index + 1
            let ready = available && index == min(streak, rewards.count - 1)
            let claimed = !ready && day <= streak
            let coins = rewards[index]
            let tile = RoundedRectangle(cornerRadius: 11, style: .continuous)
            VStack(spacing: 5) {
                Text(day == rewards.count ? "Day \(day)+" : "Day \(day)")
                    .font(.caption2.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(ready ? Palette.ink : Palette.secondary)
                Group {
                    if ready || claimed {
                        Image(systemName: claimed ? "checkmark.circle.fill" : "gift.fill")
                            .foregroundStyle(claimed ? Palette.cyan : Palette.gold)
                    } else {
                        CoinBadge.coin(diameter: 17)
                    }
                }
                .frame(minHeight: 21)
                Text("\(coins)").font(.subheadline.bold()).monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(ready ? Palette.violet.opacity(0.2) : Palette.background.opacity(0.65), in: tile)
            .overlay { if ready { tile.strokeBorder(Palette.violet) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day == rewards.count ? "Day \(day) onward" : "Day \(day)"), \(coins) coins")
            .accessibilityValue(ready ? "Ready to claim" : claimed ? "Claimed" : "")
        }
    }

    private var dailyMaze: some View {
        let challenge = store.dailyChallenge
        let solved = store.progress.hasCompletedDailyChallenge(challenge)
        let playTitle = solved ? "Replay maze" : "Play maze"
        return VStack(alignment: .leading, spacing: 14) {
            rowLayout {
                VStack(alignment: .leading, spacing: 6) {
                    heading("Daily maze")
                    Text(challenge.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                    HStack(spacing: 6) {
                        if solved {
                            Image(systemName: "checkmark.seal.fill").accessibilityHidden(true)
                        } else {
                            CoinBadge.coin(diameter: 17)
                        }
                        Text(solved ? "\(challenge.reward) coins earned" : "\(challenge.reward) coins")
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(solved ? Palette.cyan : Palette.gold)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ChallengeBoardPreview(level: challenge.level)
                    .frame(width: 84, height: 84)
            }
            rowLayout {
                Button { store.openDaily(replayCompleted: true); onPlay() } label: {
                    Label(playTitle, systemImage: solved ? "arrow.clockwise" : "play.fill")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Palette.background)
                        .background(Palette.cyan, in: actionShape)
                }
                .buttonStyle(CardButtonStyle())
                .accessibilityLabel(solved ? "Replay daily maze" : "Play today's challenge")
                .accessibilityInputLabels([Text(playTitle)])
                .accessibilityIdentifier("playDaily")
                ChallengeShareButton(title: "Share", onPresentationChanged: onSharePresentationChanged) {
                    try ChallengeLink.make(level: challenge.level, title: "Daily maze · \(challenge.id)",
                                           moves: store.dailyChallengeShareMoves)
                }
                .accessibilityLabel(store.dailyChallengeShareMoves == nil ? "Share today's maze" : "Challenge a friend")
                .accessibilityInputLabels([Text("Share")])
                .controlSize(.large)
                .padding(.horizontal, 8)
            }
            .font(.headline)
        }
        .padding(16)
        .background(panel)
    }

    private var gameCenter: some View {
        Button(action: onShowGameCenter) {
            HStack(spacing: 12) {
                Image(systemName: "trophy.fill").foregroundStyle(Palette.gold)
                Text("Achievements & leaderboards")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(Palette.secondary)
            }
            .padding(16)
            .background(panel)
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel("Game Center, achievements and leaderboards")
        .accessibilityIdentifier("openGameCenter")
    }

    private func milestoneRow(_ milestone: MilestoneChallenge) -> some View {
        let value = milestone.progress(in: store.progress)
        let ready = milestone.isComplete(in: store.progress)
        return VStack(alignment: .leading, spacing: 10) {
            rowLayout {
                HStack {
                    Image(systemName: milestone.icon).foregroundStyle(Palette.violet)
                    Text(milestone.title).font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { store.claimMilestone(milestone.id) } label: {
                    HStack(spacing: 5) {
                        if ready {
                            Text("Claim \(milestone.reward.formatted()) coins")
                        } else {
                            CoinBadge.coin(diameter: 17)
                            Text(milestone.reward.formatted())
                        }
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(ready ? Palette.background : Palette.gold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(ready ? Palette.gold : Palette.gold.opacity(0.1), in: actionShape)
                }
                .buttonStyle(CardButtonStyle())
                .disabled(!ready)
                .accessibilityIdentifier("claimMilestone-\(milestone.id)")
                .accessibilityLabel("Claim \(milestone.reward) coins for \(milestone.subtitle)")
            }
            Text(milestone.subtitle)
                .font(.subheadline).foregroundStyle(Palette.secondary)
                .accessibilityIdentifier("milestoneTarget-\(milestone.trackID)")
            if let target = milestone.target {
                ProgressView(value: Double(value), total: Double(target)) {
                    Text("\(value.formatted()) / \(target.formatted())")
                        .font(.caption.bold()).monospacedDigit()
                }
                .tint(Palette.cyan)
            }
        }
        .padding(16)
        .background(panel)
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(.title2, design: .rounded, weight: .bold))
            .accessibilityAddTraits(.isHeader)
    }

    private var rowLayout: AnyLayout {
        dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private var actionShape: RoundedRectangle { RoundedRectangle(cornerRadius: 22) }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return shape.fill(Palette.paper).overlay { shape.strokeBorder(Palette.violet.opacity(0.12)) }
    }
}
