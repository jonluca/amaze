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
                    browseControls.id("journeyBrowse")
                    let levels = visibleLevels
                    let unlocked = store.currentUnlockedLevel
                    ForEach(levels.prefix { $0 <= unlocked }, id: \.self) { number in
                        levelRow(number)
                    }
                    let locked = levels.filter { $0 > unlocked }
                    if !locked.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 8)], spacing: 8) {
                            ForEach(locked, id: \.self) { number in
                                lockedTile(number)
                            }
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
        .alert(store.mode == .timed ? "Go to round" : "Go to level", isPresented: $jumpOpen) {
            TextField(store.mode == .timed ? "Round number" : "Level number", text: $jumpNumber)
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
            Text("Enter any positive number. Solve earlier \(store.mode == .timed ? "rounds" : "levels") to unlock later ones.")
        }
    }

    private var progressSummary: some View {
        let mode = store.mode
        let progress = store.progress
        let solved = progress.completedLevelNumbers(in: mode)
        let optimal = solved.lazy.filter { progress.hasOptimalCompletion(number: $0, mode: mode) }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: modeIcon).foregroundStyle(Palette.violet)
                Text(pathTitle)
                    .accessibilityIdentifier("journeyHeading")
                    .accessibilityAddTraits(.isHeader)
            }
            .font(.system(.title2, design: .rounded, weight: .bold))
            legendLayout {
                Label("\(solved.count) solved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Palette.cyan)
                Label("\(optimal) optimal", systemImage: "crown.fill")
                    .foregroundStyle(Palette.gold)
            }
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(solved.count) solved. \(optimal) solved in the fewest possible moves.")
            .accessibilityIdentifier("journeyLegend")
        }
        .padding(.top, 4)
    }

    private var pathTitle: String {
        switch store.mode {
        case .endless: "Classic levels"
        case .timed: "Time Rush rounds"
        case .challenge: "Limited Move levels"
        }
    }

    private var modeIcon: String {
        switch store.mode {
        case .endless: "infinity"
        case .timed: "timer"
        case .challenge: "scope"
        }
    }

    private var visibleLevels: [Int] {
        let count = min(20, Int.max - currentPageStart + 1)
        return (0..<count).map { currentPageStart + $0 }
    }

    private var latestPageStart: Int { ((max(1, store.currentUnlockedLevel) - 1) / 20) * 20 + 1 }
    private var currentPageStart: Int { max(1, pageStart ?? latestPageStart) }
    private var enteredLevelNumber: Int? {
        guard let number = Int(jumpNumber.trimmingCharacters(in: .whitespacesAndNewlines)), number > 0 else { return nil }
        return number
    }

    private var browseControls: some View {
        browseLayout {
            Text("\(store.mode == .timed ? "Rounds" : "Levels") \(currentPageStart)–\(visibleLevels.last ?? currentPageStart)")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("journeyRange")
            if dynamicTypeSize < .xxLarge { Spacer(minLength: 4) }
            HStack(spacing: 4) {
                Button { pageStart = max(1, currentPageStart - 20) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                }
                .disabled(currentPageStart == 1)
                .accessibilityLabel(store.mode == .timed ? "Earlier rounds" : "Earlier levels")
                .accessibilityIdentifier("journeyEarlier")
                Menu {
                    Button(store.mode == .timed ? "First rounds" : "First levels") { pageStart = 1 }
                    Button(store.mode == .timed ? "Current round" : "Current level") { pageStart = nil }
                    Button(store.mode == .timed ? "Go to round…" : "Go to level…") {
                        jumpNumber = ""
                        jumpOpen = true
                    }
                    .accessibilityIdentifier("journeyJumpToNumber")
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(store.mode == .timed ? "Browse rounds" : "Browse levels")
                .accessibilityIdentifier("journeyJump")
                Button {
                    guard currentPageStart <= Int.max - 20 else { return }
                    pageStart = currentPageStart + 20
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                }
                .disabled(currentPageStart > Int.max - 20)
                .accessibilityLabel(store.mode == .timed ? "Later rounds" : "Later levels")
                .accessibilityIdentifier("journeyLater")
            }
            .buttonStyle(.borderless)
            .background(Palette.paper, in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private var browseLayout: AnyLayout {
        dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
    }

    private var legendLayout: AnyLayout {
        dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 20))
    }

    private func play(_ number: Int) {
        guard number <= store.currentUnlockedLevel else { return }
        store.openLevel(number)
        onPlay()
    }

    private func lockedTile(_ number: Int) -> some View {
        let title = "\(store.mode == .timed ? "Round" : "Level") \(number)"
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
        .accessibilityHint("Solve earlier \(store.mode == .timed ? "rounds" : "levels") to unlock")
        .accessibilityIdentifier("journeyLevel_\(number)")
    }

    private func levelRow(_ number: Int) -> some View {
        let current = number == store.currentUnlockedLevel
        let solved = store.progress.hasCompleted(number: number, mode: store.mode)
        let optimal = store.progress.hasOptimalCompletion(number: number, mode: store.mode)
        let bestMoves = store.progress.bestMoves(number: number, mode: store.mode)
        let title = "\(store.mode == .timed ? "Round" : "Level") \(number)"
        let active = number == store.run.level.number && !store.isDaily && !store.isDuel
        let resumable = active && !store.hasEnded && (store.run.moves > 0 || (store.isTimeRush && (store.timeRushMazeNumber > 1 || store.isAwaitingTimeRushMaze)))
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
                        if let bestMoves {
                            Text("Best: \(bestMoves) \(bestMoves == 1 ? "move" : "moves")")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if solved {
                            Text("Solved").font(.caption).foregroundStyle(.secondary)
                        }
                        if dynamicTypeSize >= .xxLarge, current || resumable {
                            Text(resumable ? "Continue" : "Play")
                                .font(.subheadline.bold()).foregroundStyle(Palette.violet)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if optimal {
                        Image(systemName: "crown.fill")
                            .foregroundStyle(Palette.gold)
                    }
                    if dynamicTypeSize < .xxLarge, current || resumable {
                        playLabel(resumable: resumable)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel("\(title), unlocked, \(optimal ? "solved optimally" : solved ? "solved" : "not solved")\(bestMoves.map { ", best \($0) \($0 == 1 ? "move" : "moves")" } ?? "")")
            .accessibilityHint(resumable ? "Continue your saved run" : solved ? "Replay to improve your best" : "Play this \(store.mode == .timed ? "round" : "level")")
            .accessibilityIdentifier("journeyLevel_\(number)")
            if solved && store.mode != .timed {
                ChallengeShareButton(onPresentationChanged: onSharePresentationChanged) {
                    let level = MazeLevel.generate(number: number, mode: store.mode)
                    return try ChallengeLink.make(level: level, title: "\(pathTitle) · Level \(number)",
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
            if current || resumable {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Palette.violet.opacity(0.6))
            }
        }
    }

    private func playLabel(resumable: Bool) -> some View {
        Label(resumable ? "Continue" : "Play", systemImage: "play.fill")
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .foregroundStyle(Palette.background)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.violet, in: Capsule())
    }
}
