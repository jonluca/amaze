import SwiftUI

struct RewardButton: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var ads: AdService
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let kind: GameplayReward
    let title: String
    let icon: String
    var body: some View {
        if isAvailable {
            Button(action: claim) {
                HStack(spacing: 10) {
                    if isPreparingHint {
                        ProgressView().controlSize(.small)
                    } else if dynamicTypeSize < .xxLarge {
                        Image(systemName: kind == .hint ? "lightbulb.fill" : icon)
                            .font(.title3.bold())
                            .foregroundStyle(isIntroductoryHint ? Palette.background : kind == .hint ? Palette.gold : Palette.cyan)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(isIntroductoryHint ? "Free hint" : title)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                        if isPreparingHint {
                            Text("Finding best move")
                        } else if isIntroductoryHint {
                            Text("First 5 levels")
                        } else if !ads.instantRewards {
                            Label("Watch ad", systemImage: "play.rectangle.fill")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(isIntroductoryHint ? Palette.background : Palette.ink)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 17))
            .tint(isIntroductoryHint ? Palette.violet : Palette.mint)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 230)
            .controlSize(.regular)
            .disabled(ads.isPresenting || ads.isPrivacyFormPresenting || store.isRewardPending
                      || (isPreparingHint && (!ads.instantRewards || store.isHintPending)))
            .accessibilityLabel(rewardLabel)
            .accessibilityHint(rewardHint)
            .accessibilityIdentifier("reward_\(kind.rawValue)")
        }
    }

    private var isIntroductoryHint: Bool { kind == .hint && store.offersIntroductoryHints }
    private var isPreparingHint: Bool { kind == .hint && store.isPreparingOptimalHint }

    private var rewardLabel: String {
        if isIntroductoryHint { return "Free hint, first five Classic levels" }
        let action = kind == .hint ? "Show hint" : kind.title
        return ads.instantRewards ? action : "\(action), Watch ad"
    }

    private var rewardHint: String {
        if isPreparingHint { return "Finding the shortest route from your current position." }
        if isIntroductoryHint || ads.instantRewards {
            return kind == .hint ? "Shows the next direction on a shortest route." : ""
        }
        return "Watch a video ad to receive this reward."
    }

    private var isAvailable: Bool {
        if kind == .skip && store.isDaily { return false }
        if isIntroductoryHint { return true }
#if DEBUG
        if isTestHint { return true }
#endif
        return ads.canOfferReward
    }

#if DEBUG
    private var isTestHint: Bool {
        kind == .hint && (ProcessInfo.processInfo.arguments.contains("--uitesting")
            || ProcessInfo.processInfo.arguments.contains("--ui-hints"))
    }
#endif

    private func claim() {
        if ads.instantRewards && kind == .hint {
            let runID = store.runID
            store.tick()
            if store.runID == runID { store.showHint(source: "testflight") }
            return
        }
        if isIntroductoryHint { store.showHint(); return }
#if DEBUG
        if isTestHint { store.showHint(); return }
#endif
        if kind == .hint, !store.hasOptimalHint {
            Task { await store.prepareOptimalHint() }
            return
        }
        guard ads.canOfferReward else {
            ads.prepare()
            return
        }
        guard let request = store.rewardRequest(kind) else { return }
        store.beginReward()
        ads.requestReward(onReward: { store.applyReward(request, source: $0) }, onDismiss: { store.finishReward() })
    }
}
