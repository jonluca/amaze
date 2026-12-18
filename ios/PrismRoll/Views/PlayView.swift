import SwiftUI
import Combine

struct PlayView: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var duel: DuelService
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var settledRunID: UUID?
    @State private var tutorialRunID: UUID?
    @State private var awardRunID: UUID?
    @State private var presentedCompletionRunID: UUID?
    let isActive: Bool
    let onRestart: () -> Void
    let onCompletionReady: (UUID) -> Void
    let onReady: (Bool, UUID) -> Void

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 570
            let renderRunID = store.runID
            let renderInputID = store.inputID
            Group {
                if dynamicTypeSize.isAccessibilitySize || (compact && (dynamicTypeSize >= .xxLarge || store.progress.directionButtonsEnabled)) {
                    VStack(spacing: 0) {
                        board(runID: renderRunID, inputID: renderInputID)
                            .frame(height: max(160, geometry.size.height * 0.38))
                        ScrollView {
                            VStack(spacing: 20) {
                                modeControls
                                headline(compact: true)
                                directionControls
                                rewardControls
                                instructions
                            }
                            .padding(20)
                        }
                        .background(Palette.background)
                        .accessibilityIdentifier("accessiblePlayControls")
                    }
                } else {
                    VStack(spacing: compact ? 10 : 14) {
                        modeControls.padding(.horizontal, 20)
                        headline(compact: compact).padding(.horizontal, 24)
                        board(runID: renderRunID, inputID: renderInputID)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .frame(minHeight: 130)
                        directionControls.padding(.horizontal, 20)
                        rewardControls.padding(.horizontal, 20)
                        instructions.padding(.horizontal, 20)
                    }
                    .padding(.vertical, compact ? 8 : 12)
                }
            }
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(!hasResult && !showsAward)
            .accessibilityHidden(hasResult || showsAward)
            .overlay {
                if showsAward {
                    ZStack {
                        Palette.background.opacity(0.35)
                        ScrollView {
                            PerfectSolveAward(moves: store.run.moves)
                                .padding(20)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .defaultScrollAnchor(.center)
                    }
                } else if hasResult {
                    ZStack {
                        Palette.background.opacity(0.8)
                        ScrollView {
                            CompletionView().padding(20)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .defaultScrollAnchor(.center)
                    }
                }
            }
        }
        .background { MazeBackdrop(theme: store.theme).ignoresSafeArea() }
        .tint(Palette.ink)
        .onAppear { tutorialRunID = store.showsTutorial ? store.runID : nil }
        .onChange(of: store.runID) { _, runID in
            tutorialRunID = store.showsTutorial ? runID : nil
            awardRunID = nil
            presentedCompletionRunID = nil
        }
        .onChange(of: store.hasEnded) { _, ended in
            if !ended { settledRunID = nil }
        }
        .task(id: completionToPresent) {
            guard let runID = completionToPresent, presentedCompletionRunID != runID else { return }
            await presentCompletion(for: runID)
        }
    }

    private func board(runID: UUID, inputID: UUID) -> some View {
        MazeSceneView(level: store.run.level, position: store.run.position, painted: store.run.painted,
                      skin: store.skin, isComplete: store.run.isComplete, isFailed: store.isFailed,
                      moveCount: store.run.moves, theme: store.theme,
                      resetID: runID, isActive: isActive, hapticsEnabled: store.progress.hapticsEnabled,
                      moveEvents: store.moveEvents.eraseToAnyPublisher(),
                      levelTransitions: store.levelTransitionEvents.eraseToAnyPublisher(),
                      onReady: { onReady($0, runID) },
                      onResultReady: {
                          guard store.runID == runID else { return }
                          settledRunID = runID
                      },
                      onSwipe: { store.move($0, for: inputID) })
            .accessibilityIdentifier("mazeBoard")
    }

    @ViewBuilder
    private var modeControls: some View {
        if store.isDaily {
            let layout = dynamicTypeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Label("Daily challenge", systemImage: "calendar")
                if dynamicTypeSize < .xxLarge { Spacer() }
                Button("Back to play", action: store.endSpecialSession)
            }
            .font(.subheadline)
        } else if !store.isDuel {
            ModePicker()
        }
    }

    @ViewBuilder
    private var rewardControls: some View {
        if store.isDuel {
            opponentBar
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) { rewardButtons }
        } else {
            HStack(spacing: 12) { rewardButtons }
                .frame(maxWidth: 460)
        }
    }

    @ViewBuilder
    private var rewardButtons: some View {
        RewardButton(kind: .hint, title: "Hint", icon: "lightbulb")
        if store.clock != nil {
            RewardButton(kind: .extraTime, title: "+30 seconds", icon: "timer")
        } else if store.run.remainingMoves != nil {
            RewardButton(kind: .extraMoves, title: "+3 moves", icon: "scope")
        } else {
            RewardButton(kind: .skip, title: "Skip level", icon: "forward.end")
        }
    }

    @ViewBuilder
    private var instructions: some View {
        if tutorialRunID == store.runID && !store.progress.tutorialDismissed {
            TutorialTipView(hasMoved: store.run.moves > 0,
                            instruction: store.hint != nil || store.isHintPending || store.blockedDirection != nil ? hintText : nil,
                            onDismiss: store.dismissTutorial)
        } else {
            Label(hintText, systemImage: instructionIcon)
                .font(.system(.subheadline, design: .rounded, weight: store.hint == nil ? .medium : .bold))
                .foregroundStyle(store.hint == nil ? Palette.ink.opacity(0.88) : Palette.gold)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("playInstructions")
        }
    }

    @ViewBuilder
    private var directionControls: some View {
        if store.progress.directionButtonsEnabled {
            DirectionControls(enabled: isActive && store.acceptsGameplayInput && !hasResult,
                              sessionID: store.inputID, onMove: store.move)
        }
    }

    private var hasResult: Bool {
        ((store.isFailed || (store.isDuel && store.run.isComplete && presentedCompletionRunID == store.runID)) && settledRunID == store.runID)
            || (store.isDuel && duel.didWin != nil && !store.run.isComplete)
    }

    private var showsAward: Bool { isActive && awardRunID == store.runID }

    private var completionToPresent: UUID? {
        isActive && store.run.isComplete && settledRunID == store.runID ? store.runID : nil
    }

    @MainActor
    private func presentCompletion(for runID: UUID) async {
        let finishedRun = store.run
        // Native proofs have no time cutoff. Celebrate one that's ready while
        // allowing pending proofs to update saved crowns after the next level.
        let result = store.completedRunOptimalityIfReady(for: runID)
        guard !Task.isCancelled, store.runID == runID else { return }
        if result == .optimal {
            awardRunID = runID
            if voiceOverEnabled {
                UIAccessibility.post(notification: .announcement,
                                     argument: "Perfect solve. \(finishedRun.moves) moves. Best possible.")
            }
            // This is the visible celebration interval, after the final roll.
            // Returning from a menu gives the player the full reveal again.
            do { try await Task.sleep(for: .seconds(voiceOverEnabled ? 1.5 : 0.65)) }
            catch { return }
        }
        guard !Task.isCancelled, store.runID == runID else { return }
        awardRunID = nil
        presentedCompletionRunID = runID
        if !store.isDuel { onCompletionReady(runID) }
    }

    private var instructionIcon: String {
        if let hint = store.hint { return "arrow.\(hint.rawValue).circle.fill" }
        if store.isHintPending { return "hourglass" }
        return store.blockedDirection == nil ? "hand.draw" : "arrow.triangle.turn.up.right.diamond"
    }

    private var hintText: String {
        if let hint = store.hint { return "Swipe \(hint.rawValue)" }
        if store.isHintPending { return "Finding the shortest route…" }
        if store.blockedDirection != nil { return "Wall ahead. Try another direction." }
        if store.isTimeRush {
            if store.clock?.hasStarted == false {
                return "Paint all \(store.timeRushMazeCount) mazes on one timer. Your first swipe starts the clock."
            }
            return "Paint every path. The next maze starts automatically."
        }
        if store.clock?.hasStarted == false { return "Your first swipe starts the clock" }
        if store.run.moves == 0 { return "Swipe anywhere to roll to a wall. Paint every path." }
        return "Swipe to roll. Paint every path."
    }

    private func headline(compact: Bool) -> some View {
        let stacked = dynamicTypeSize >= .xxLarge
        return VStack(alignment: .leading, spacing: 4) {
            headlineRow(compact: compact, stacked: stacked)
            if store.isClassic && !stacked { runSummary }
        }
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headlineRow(compact: Bool, stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: store.isClassic ? 6 : 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                if store.isDuel {
                    Label("Live Duel", systemImage: "person.2")
                        .font(.subheadline.bold()).foregroundStyle(Palette.violet)
                } else if store.isTimeRush {
                    Text("Maze \(store.timeRushMazeNumber) of \(store.timeRushMazeCount)")
                        .font(.subheadline.bold()).foregroundStyle(Palette.cyan)
                        .accessibilityIdentifier("timeRushStage")
                } else if !store.run.level.coinCells.isEmpty {
                    HStack(spacing: 5) {
                        CoinBadge.coin(diameter: 17)
                        Text("Coin Rush · \(store.run.collectedCoinCells.count)/\(store.run.level.coinCells.count)")
                            .font(.subheadline.bold()).foregroundStyle(Palette.gold)
                            .accessibilityLabel("Coin Rush, \(store.run.collectedCoinCells.count) of \(store.run.level.coinCells.count) coins collected")
                    }
                }
                Text(store.isDuel ? "Race to paint" : store.isDaily ? "Today’s maze" : (store.isTimeRush ? "Round \(store.run.level.number)" : "Level \(store.run.level.number)"))
                    .font(.system(compact || store.isDaily ? .title : .largeTitle, design: .rounded, weight: .heavy))
                    .lineLimit(stacked ? nil : (store.isClassic ? 1 : 2))
                    .minimumScaleFactor(stacked ? 1 : 0.82)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("levelTitle")
                if !store.isClassic || stacked { runSummary }
            }
            if !stacked { Spacer(minLength: 0) }
            if !store.isDuel {
                HStack(spacing: 12) {
                    if store.isClassic {
                        Button(action: store.undoMove) {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                                .font(.headline)
                                .frame(minHeight: 32)
                        }
                        .accessibilityLabel("Undo move")
                        .accessibilityHint("Go back one swipe.")
                        .accessibilityIdentifier("undoMove")
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(!isActive || !store.canUndo)
                    } else if let clock = store.clock {
                        let status = clock.hasStarted ? (store.clockRunning ? "Time left" : "Paused") : "Ready"
                        budget(label: status, urgent: clock.remainingSeconds <= 10) {
                            Text(store.timerText).accessibilityIdentifier("timeRemaining")
                        }
                    } else if let remaining = store.run.remainingMoves {
                        budget(label: "Moves left", urgent: remaining < 4) { Text(remaining.formatted()) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(remaining) moves left")
                            .accessibilityIdentifier("movesRemaining")
                    }
                    Button(action: onRestart) {
                        Label(store.isTimeRush ? "Restart round" : "Restart level", systemImage: "arrow.counterclockwise")
                            .font(.headline)
                            .frame(minWidth: 24, minHeight: 32)
                    }
                    .accessibilityLabel(store.isTimeRush ? "Restart round" : "Restart level")
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                }
            }
        }
    }

    private func budget(label: String, urgent: Bool, @ViewBuilder value: () -> some View) -> some View {
        let tint = urgent ? Palette.accent : Palette.cyan
        return VStack(spacing: 1) {
            value().font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var runSummary: some View {
        let layout = dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(store.run.moves == 1 ? "1 move" : "\(store.run.moves) moves")
                .monospacedDigit()
                .accessibilityIdentifier("moveCount")
            if store.isClassic {
                PerfectMoveCount(level: store.run.level, knownMinimum: store.progress.optimalMoves(for: store.run.level),
                                 feedback: store.progress.perfectFeedbackEnabled ? PerfectMoveFeedback(run: store.run) : nil,
                                 hapticsEnabled: store.progress.hapticsEnabled, isActive: isActive)
                    .id(store.runID)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Palette.ink.opacity(0.89))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var opponentBar: some View {
        HStack {
            ProgressView(value: duel.opponentProgress) {
                Label(duel.opponentName, systemImage: "person.fill").lineLimit(1)
            } currentValueLabel: {
                Text("\(Int(duel.opponentProgress * 100))%")
            }
            Button("Leave") { duel.cancel(); store.endSpecialSession() }
                .buttonStyle(.bordered)
        }
        .font(.caption)
        .tint(Palette.cyan)
    }
}
