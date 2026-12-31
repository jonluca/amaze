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
                ForEach(store.progress.currentMilestones, content: milestoneRow)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var dailyRewards: some View {
        let streak = store.currentStreak
        let streakLabel = streak == 1 ? "1 day" : "\(streak) days"
        let reward = store.dailyReward
        let available = reward > 0
        return VStack(spacing: 14) {
            AdaptiveRow(vertical: 10) {
                heading("Daily rewards")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(streakLabel, systemImage: "flame.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(Palette.accent)
                    .accessibilityLabel("Current streak, \(streakLabel)")
            }
            let days = rewardDays(streak: streak, available: available)
            if dynamicTypeSize >= .xxLarge {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: dayWidth))]) { days }
            } else {
                HStack(spacing: 5) { days }
            }
            action(available ? Palette.violet : Palette.cyan, enabled: available, perform: store.claimDaily) {
                Label(available ? "Claim \(reward) coins" : "Claimed · Come back tomorrow",
                      systemImage: available ? "gift.fill" : "checkmark.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 2)
            }
            .accessibilityIdentifier("claimDaily")
        }
        .padding(16)
        .background(panel)
    }

    private enum RewardDay: String {
        case ready = "Ready to claim", claimed = "Claimed", upcoming = ""
    }

    private func rewardDays(streak: Int, available: Bool) -> some View {
        let rewards = ProgressData.dailyRewards
        let next = available ? min(streak, rewards.count - 1) : nil
        return ForEach(rewards.indices, id: \.self) { index in
            let day = index + 1
            let status: RewardDay = index == next ? .ready : day <= streak ? .claimed : .upcoming
            let ready = status == .ready
            let coins = rewards[index]
            let tile = RoundedRectangle(cornerRadius: 11, style: .continuous)
            VStack(spacing: 5) {
                Text(day == rewards.count ? "Day \(day)+" : "Day \(day)")
                    .font(.caption2.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(ready ? Palette.ink : Palette.secondary)
                Group {
                    switch status {
                    case .ready: Image(systemName: "gift.fill").foregroundStyle(Palette.gold)
                    case .claimed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.cyan)
                    case .upcoming: CoinBadge.coin(diameter: 17)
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
            .accessibilityValue(status.rawValue)
        }
    }

    private var dailyMaze: some View {
        let challenge = store.dailyChallenge
        let solved = store.progress.hasCompletedDailyChallenge(challenge)
        let playTitle = solved ? "Replay maze" : "Play maze"
        return VStack(alignment: .leading, spacing: 14) {
            AdaptiveRow(vertical: 10) {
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
            AdaptiveRow(vertical: 10) {
                action(Palette.cyan) {
                    store.openDaily(replayCompleted: true)
                    onPlay()
                } label: {
                    Label(playTitle, systemImage: solved ? "arrow.clockwise" : "play.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 2)
                }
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
        let ready = value == milestone.target
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(vertical: 10) {
                HStack {
                    Image(systemName: milestone.icon).foregroundStyle(Palette.violet)
                    Text(milestone.title).font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                action(Palette.gold, enabled: ready) {
                    store.claimMilestone(milestone.id)
                } label: {
                    HStack(spacing: 5) {
                        if !ready { CoinBadge.coin(diameter: 17) }
                        Text(ready ? "Claim \(milestone.reward.formatted()) coins" : milestone.reward.formatted())
                    }
                    .font(.subheadline.bold())
                }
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

    private func action(_ tint: Color, enabled: Bool = true, perform: @escaping () -> Void,
                        @ViewBuilder label: () -> some View) -> some View {
        Button(action: perform) {
            label()
                .foregroundStyle(enabled ? Palette.background : tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(enabled ? tint : tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(CardButtonStyle())
        .disabled(!enabled)
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return shape.fill(Palette.paper).overlay { shape.strokeBorder(Palette.violet.opacity(0.12)) }
    }
}
