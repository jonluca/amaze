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
            Button(action: watch) {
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
                        } else {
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
            .disabled(ads.isPresenting || ads.isPrivacyFormPresenting || store.isRewardPending || isPreparingHint)
            .accessibilityLabel(isIntroductoryHint ? "Free hint, first five Classic levels" : "\(kind == .hint ? "Show hint" : kind.title), Watch ad")
            .accessibilityHint(isPreparingHint ? "Finding the shortest route from your current position." : isIntroductoryHint ? "Shows the next direction on a shortest route." : "Watch a video ad to receive this reward.")
            .accessibilityIdentifier("reward_\(kind.rawValue)")
        }
    }

    private var isIntroductoryHint: Bool { kind == .hint && store.offersIntroductoryHints }
    private var isPreparingHint: Bool { kind == .hint && store.isPreparingOptimalHint }

    private var isAvailable: Bool {
        if isIntroductoryHint { return true }
#if DEBUG
        if isTestHint { return true }
#endif
        return ads.canShowRewarded
    }

#if DEBUG
    private var isTestHint: Bool {
        kind == .hint && (ProcessInfo.processInfo.arguments.contains("--uitesting")
            || ProcessInfo.processInfo.arguments.contains("--ui-hints"))
    }
#endif

    private func watch() {
        if isIntroductoryHint { store.showHint(); return }
#if DEBUG
        if isTestHint { store.showHint(); return }
#endif
        if kind == .hint, !store.hasOptimalHint {
            Task { await store.prepareOptimalHint() }
            return
        }
        guard ads.canShowRewarded else {
            ads.prepare()
            return
        }
        guard let request = store.rewardRequest(kind) else { return }
        store.beginReward()
        ads.presentRewarded(onReward: { store.applyReward(request) }, onDismiss: { store.finishReward() })
    }
}
