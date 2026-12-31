import SwiftUI

struct JourneyView: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 74
    @State private var pageStart: Int?
    @State private var jumpOpen = false
    @State private var jumpNumber = ""
    var onSharePresentationChanged: (Bool) -> Void = { _ in }
    let onPlay: () -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ModePicker()
                    progressSummary
                    let levels = visibleLevels
                    browseControls(levels.lowerBound, levels.upperBound).id("journeyBrowse")
                    let unlocked = store.currentUnlockedLevel
                    ForEach(levels.prefix { $0 <= unlocked }, id: \.self, content: levelRow)
                    let locked = levels.drop { $0 <= unlocked }
                    if !locked.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 8)], spacing: 8) {
                            ForEach(locked, id: \.self, content: lockedTile)
                        }
                    }
                    Text(store.mode == .timed
                         ? "Earn a crown by solving all five mazes in the fewest moves. Unfinished rounds resume where you left off. Each round pays coins once."
                         : "Earn a crown by solving a level in the fewest moves. Replay to improve your best. Each level pays coins once, and each mode saves separately.")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: pageStart) { _, _ in scroll.scrollTo("journeyBrowse", anchor: .top) }
            .onChange(of: store.mode) { _, _ in pageStart = nil }
        }
        .alert("Go to \(path.unit)", isPresented: $jumpOpen) {
            TextField("\(path.unit.capitalized) number", text: $jumpNumber)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("journeyJumpNumber")
            Button("Go") {
                guard let number = enteredLevelNumber else { return }
                pageStart = number
            }
            .disabled(enteredLevelNumber == nil)
            .accessibilityIdentifier("journeyJumpGo")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter any positive number. Solve earlier \(path.unit)s to unlock later ones.")
        }
    }

    private var progressSummary: some View {
        let (solved, optimal) = store.progress.completionCounts(in: store.mode)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: path.icon).foregroundStyle(Palette.violet)
                Text(path.title)
                    .accessibilityIdentifier("journeyHeading")
                    .accessibilityAddTraits(.isHeader)
            }
            .font(.system(.title2, design: .rounded, weight: .bold))
            AdaptiveRow(horizontal: 20, vertical: 8) {
                Label("\(solved) solved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Palette.cyan)
                Label("\(optimal) optimal", systemImage: "crown.fill")
                    .foregroundStyle(Palette.gold)
            }
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(solved) solved. \(optimal) solved in the fewest possible moves.")
            .accessibilityIdentifier("journeyLegend")
        }
        .padding(.top, 4)
    }

    private var path: (title: String, icon: String, unit: String) {
        switch store.mode {
        case .endless: ("Classic levels", "infinity", "level")
        case .timed: ("Time Rush rounds", "timer", "round")
        case .challenge: ("Limited Move levels", "scope", "level")
        }
    }

    private let pageSize = 20

    private var visibleLevels: ClosedRange<Int> {
        let latest = (max(1, store.currentUnlockedLevel) - 1) / pageSize * pageSize + 1
        let first = pageStart ?? latest
        return first...(first + min(pageSize - 1, Int.max - first))
    }

    private var enteredLevelNumber: Int? {
        guard let number = Int(jumpNumber.trimmingCharacters(in: .whitespacesAndNewlines)), number > 0 else { return nil }
        return number
    }

    private func browseControls(_ first: Int, _ last: Int) -> some View {
        let next = last < Int.max ? last + 1 : nil
        return AdaptiveRow(horizontal: 4, vertical: 4) {
            Text("\(path.unit.capitalized)s \(first)–\(last)")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("journeyRange")
            if dynamicTypeSize < .xxLarge { Spacer(minLength: 4) }
            HStack(spacing: 4) {
                Button { pageStart = max(1, first - pageSize) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                }
                .disabled(first == 1)
                .accessibilityLabel("Earlier \(path.unit)s")
                .accessibilityIdentifier("journeyEarlier")
                Menu {
                    Button("First \(path.unit)s") { pageStart = 1 }
                    Button("Current \(path.unit)") { pageStart = nil }
                    Button("Go to \(path.unit)…") {
                        jumpNumber = ""
                        jumpOpen = true
                    }
                    .accessibilityIdentifier("journeyJumpToNumber")
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Browse \(path.unit)s")
                .accessibilityIdentifier("journeyJump")
                Button { pageStart = next } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                }
                .disabled(next == nil)
                .accessibilityLabel("Later \(path.unit)s")
                .accessibilityIdentifier("journeyLater")
            }
            .buttonStyle(.borderless)
            .background(Palette.paper, in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private func play(_ number: Int) {
        guard number <= store.currentUnlockedLevel else { return }
        store.openLevel(number)
        onPlay()
    }

    private func lockedTile(_ number: Int) -> some View {
        let title = "\(path.unit.capitalized) \(number)"
        return Button { play(number) } label: {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.caption)
                Text(number.formatted())
                    .font(.system(.body, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Palette.paper, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(CardButtonStyle())
        .disabled(true)
        .accessibilityLabel("\(title), locked, not solved")
        .accessibilityHint("Solve earlier \(path.unit)s to unlock")
        .accessibilityIdentifier("journeyLevel_\(number)")
    }

    private func levelRow(_ number: Int) -> some View {
        let solved = store.progress.hasCompleted(number: number, mode: store.mode)
        let optimal = store.progress.hasOptimalCompletion(number: number, mode: store.mode)
        let best = store.progress.bestMoves(number: number, mode: store.mode).map { "\($0) \($0 == 1 ? "move" : "moves")" }
        let result = optimal ? "solved optimally" : solved ? "solved" : "not solved"
        let title = "\(path.unit.capitalized) \(number)"
        let active = store.session == .solo && number == store.run.level.number
        let hasProgress = store.run.moves > 0 || (store.isTimeRush && store.timeRushMazeNumber > 1) || store.isAwaitingTimeRushMaze
        let resumable = active && !store.hasEnded && hasProgress
        let highlighted = resumable || number == store.currentUnlockedLevel
        let action = resumable ? "Continue" : "Play"
        return VStack(alignment: .leading, spacing: 4) {
            Button { play(number) } label: {
                HStack(spacing: 12) {
                    if active && !dynamicTypeSize.isAccessibilitySize {
                        ChallengeBoardPreview(level: store.run.level)
                            .frame(width: 52, height: 52)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: solved ? "checkmark.circle.fill" : "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(solved ? Palette.cyan : Palette.violet)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(.headline, design: .rounded, weight: .bold))
                        if let best {
                            Text("Best: \(best)").font(.caption).foregroundStyle(.secondary)
                        } else if solved {
                            Text("Solved").font(.caption).foregroundStyle(.secondary)
                        }
                        if dynamicTypeSize >= .xxLarge, highlighted {
                            Text(action)
                                .font(.subheadline.bold()).foregroundStyle(Palette.violet)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if optimal {
                        Image(systemName: "crown.fill")
                            .foregroundStyle(Palette.gold)
                    }
                    if dynamicTypeSize < .xxLarge, highlighted {
                        playLabel(action)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel("\(title), unlocked, \(result)\(best.map { ", best \($0)" } ?? "")")
            .accessibilityHint(resumable ? "Continue your saved run" : solved ? "Replay to improve your best" : "Play this \(path.unit)")
            .accessibilityIdentifier("journeyLevel_\(number)")
            if solved && store.mode != .timed {
                ChallengeShareButton(onPresentationChanged: onSharePresentationChanged) {
                    let level = MazeLevel.generate(number: number, mode: store.mode)
                    return try ChallengeLink.make(level: level, title: "\(path.title) · Level \(number)",
                                                  moves: store.progress.bestMoves(for: level))
                }
                .font(.subheadline)
            }
            if store.progress.canClaimAdBonus(number: number, mode: store.mode) {
                CompletionBonusButton(number: number, mode: store.mode)
            }
        }
        .padding(14)
        .background(Palette.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Palette.violet.opacity(0.6))
            }
        }
    }

    private func playLabel(_ action: String) -> some View {
        Label(action, systemImage: "play.fill")
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .foregroundStyle(Palette.background)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.violet, in: Capsule())
    }
}
