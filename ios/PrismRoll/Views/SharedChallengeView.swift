import AudioToolbox
import SwiftUI

struct SharedChallengeView: View {
    private enum BoardPhase: Equatable { case preparing, playing(UUID), finished(UUID) }

    @StateObject private var session: SharedChallengeSession
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var phase = BoardPhase.preparing
    @State private var shareOpen = false

    init(challenge: SharedChallenge) {
        _session = StateObject(wrappedValue: SharedChallengeSession(challenge: challenge))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 12) {
                    VStack(spacing: 5) {
                        Text(session.challenge.title).font(.headline).multilineTextAlignment(.center)
                        if let target = session.challenge.senderMoves {
                            Text("Friend's score: \(target) moves").foregroundStyle(.secondary)
                        }
                        Text("\(session.run.moves) moves").monospacedDigit()
                            .accessibilityIdentifier("sharedChallengeMoves")
                    }
                    .padding(.horizontal)
                    board
                        .frame(minHeight: 150, maxHeight: .infinity)
                    ScrollView {
                        controls.padding(.horizontal, 20)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: dynamicTypeSize.isAccessibilitySize ? geometry.size.height * 0.43 : 220)
                }
                .padding(.vertical, 12)
            }
            .background { MazeBackdrop(theme: store.theme).ignoresSafeArea() }
            .navigationTitle("Friend challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("closeSharedChallenge")
                }
            }
            .gameplaySwipes(enabled: acceptsInput, sessionID: session.runID, onSwipe: move)
        }
        .tint(Palette.cyan)
        .preferredColorScheme(.dark)
    }

    private var isActive: Bool { scenePhase == .active && !shareOpen }
    private var acceptsInput: Bool { isActive && phase == .playing(session.runID) && !session.run.isComplete }

    private var board: some View {
        let runID = session.runID
        return MazeSceneView(run: session.run, skin: store.skin, theme: store.theme, resetID: runID, isActive: isActive,
                             hapticsEnabled: store.progress.hapticsEnabled, moveEvents: session.moveEvents.eraseToAnyPublisher(),
                             onReady: { ready in
                                 guard runID == session.runID, !session.run.isComplete else { return }
                                 phase = ready ? .playing(runID) : .preparing
                             },
                             onResultReady: { if runID == session.runID { phase = .finished(runID) } },
                             onSwipe: { move($0, runID) })
            .accessibilityIdentifier("sharedChallengeBoard")
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if phase == .finished(session.runID) {
                Label("Maze painted!", systemImage: "checkmark.seal.fill")
                    .font(.title2.bold()).foregroundStyle(Palette.cyan)
                    .accessibilityIdentifier("sharedChallengeComplete")
                if let target = session.challenge.senderMoves {
                    Text(session.run.moves < target ? "You found a shorter route." : session.run.moves == target
                         ? "You matched your friend's score." : "Try again to find a shorter route.")
                        .multilineTextAlignment(.center)
                }
                ChallengeShareButton(onPresentationChanged: { shareOpen = $0 }) {
                    try ChallengeLink.make(level: session.run.level, title: session.challenge.title, moves: session.run.moves)
                }
            } else {
                Text("Swipe to roll to a wall. Paint every path.").font(.subheadline)
                    .multilineTextAlignment(.center)
                if store.progress.directionButtonsEnabled {
                    DirectionControls(enabled: acceptsInput, sessionID: session.runID, onMove: move)
                }
            }
            Button(session.run.isComplete ? "Play again" : "Restart maze", action: session.restart)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("restartSharedChallenge")
        }
    }

    private func move(_ direction: MoveDirection, _ runID: UUID) {
        guard acceptsInput else { return }
        let previousMoves = session.run.moves
        session.move(direction, for: runID)
        if store.progress.soundEnabled && session.run.moves > previousMoves { AudioServicesPlaySystemSound(1104) }
    }
}
