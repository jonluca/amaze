import SwiftUI

struct PerfectMoveCount: View {
    let level: MazeLevel
    let knownMinimum: Int?
    let feedback: PerfectMoveFeedback?
    let hapticsEnabled: Bool
    let isActive: Bool
    @State private var calculatedMinimum: Int?
    @State private var completedAttempt: Int?
    @State private var attempt = 0
    @State private var movesOnEntry = 0
    @State private var didBreakCrown = false

    private var minimum: Int? {
        MazePerfectMoveCatalog.minimumMoves(for: level) ?? knownMinimum ?? calculatedMinimum
    }

    var body: some View {
        let target = minimum
        let extra = target.flatMap { feedback?.extraMoves(over: $0) } ?? 0
        VStack(alignment: .leading, spacing: 0) {
            if let target {
                counter(target: target, extra: extra)
            } else if completedAttempt == attempt {
                Button { attempt += 1 } label: {
                    Label("Retry perfect count", systemImage: "arrow.clockwise")
                }
                .accessibilityHint("Calculate the minimum number of moves for this level")
                .accessibilityIdentifier("retryPerfectMoveCount")
            } else {
                // Keep the row visible while native optimization proves the
                // answer. Playing the maze never waits for this calculation.
                Label("Calculating perfect…", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("perfectMoveCountLoading")
            }
        }
        .task(id: attempt) {
            guard target == nil, completedAttempt != attempt else { return }
            let requested = attempt
            let minimum = await MazeMinimumMoveCache.shared.minimumMoves(for: level)
            guard !Task.isCancelled, requested == attempt else { return }
            calculatedMinimum = minimum
            completedAttempt = requested
        }
        // Restoring a run or enabling feedback should show the current count silently.
        .onChange(of: isActive && feedback != nil, initial: true) { _, _ in
            movesOnEntry = feedback?.moves ?? 0
        }
        .onChange(of: extra > 0) { _, missed in
            guard missed, isActive, let feedback, feedback.moves > movesOnEntry, !didBreakCrown else { return }
            didBreakCrown = true
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement,
                                     argument: "Perfect is out of reach. \(extraDescription(extra)).")
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.55), trigger: didBreakCrown) { _, broken in
            broken && hapticsEnabled
        }
    }

    private func counter(target: Int, extra: Int) -> some View {
        let caption = "Perfect: \(target) \(target == 1 ? "move" : "moves")"
        return HStack(spacing: 6) {
            PerfectCrown(isBroken: extra > 0, breakTrigger: didBreakCrown)
            if extra > 0 {
                Text("Perfect: \(target)")
                    .foregroundStyle(Palette.ink.opacity(0.75))
                Text("(+\(extra))")
                    .monospacedDigit()
                    .foregroundStyle(Palette.accent)
            } else {
                Text(caption).foregroundStyle(Palette.gold)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityValue(extra > 0 ? extraDescription(extra) : "")
        .accessibilityHint("Fewest moves from the start of this level")
        .accessibilityIdentifier("perfectMoveCount")
    }

    private func extraDescription(_ count: Int) -> String {
        let amount = count == 1 ? "1 extra move" : "\(count) extra moves"
        return feedback?.isExact == true ? amount : "At least \(amount)"
    }
}
