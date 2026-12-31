import CoreHaptics
import UIKit

/// The player controls visibility. A new ID on suspension invalidates late callbacks.
@MainActor
final class CoreMazeHapticOutput: MazeHapticOutput {
    private enum Roll { case idle, active, usedFallback }

    var onInterruption: (() -> Void)?
    private let worker = CHHapticEngine.capabilitiesForHardware().supportsHaptics ? MazeHapticEngineWorker() : nil
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let completion = UINotificationFeedbackGenerator()
    private var sessionID = UUID()
    private var ready = false
    private var roll = Roll.idle

    init() {
        worker?.setHandlers(
            availability: { [weak self] id, status in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id else { return }
                    self.ready = status == .ready
                    if status == .unavailable { self.coverRoll() }
                }
            },
            interruption: { [weak self] id in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id else { return }
                    self.onInterruption?()
                }
            }
        )
    }

    func prepare() {
        impact.prepare()
        completion.prepare()
        worker?.prepare(sessionID: sessionID)
    }

    func setRolling(_ rolling: Bool) {
        if !rolling { roll = .idle }
        else if roll == .idle {
            roll = .active
            if !ready { coverRoll() }
        }
        worker?.setRolling(rolling, sessionID: sessionID)
    }

    private func coverRoll() {
        guard roll == .active else { return }
        roll = .usedFallback
        playStep()
    }

    func playCompletion() {
        roll = .idle
        if let worker, ready { worker.playCompletion(sessionID: sessionID) }
        else { completion.notificationOccurred(.success) }
    }

    func playStep() { impact.impactOccurred(intensity: 0.90) }

    func stop() {
        roll = .idle
        worker?.stop(sessionID: sessionID)
    }

    func suspend() {
        worker?.suspend(sessionID: sessionID)
        sessionID = UUID()
        ready = false
        roll = .idle
    }

    deinit { worker?.shutdown() }
}
