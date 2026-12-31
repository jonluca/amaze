import CoreHaptics
import AVFAudio

final class CoreMazeHapticHardware: MazeHapticHardware {
    private enum Failure: Error { case playerUnavailable }
    private let engine: CHHapticEngine
    private var players: (roll: any CHHapticAdvancedPatternPlayer, completion: any CHHapticPatternPlayer)?

    init() throws {
        engine = try CHHapticEngine(audioSession: nil)
        engine.playsHapticsOnly = true
        // The worker keeps the engine warm throughout each visible session.
        engine.isAutoShutdownEnabled = false
    }

    func setInterruptionHandler(_ handler: @escaping @Sendable () -> Void) {
        engine.stoppedHandler = { _ in handler() }
        engine.resetHandler = handler
    }

    func start(completion: @escaping @Sendable (Error?) -> Void) {
        engine.start(completionHandler: completion)
    }

    func preparePlayers() throws {
        let roll = try engine.makeAdvancedPlayer(with: MazeHapticPatterns.rolling())
        roll.loopEnabled = true
        roll.loopEnd = MazeHapticPatterns.rollingDuration
        players = (roll, try engine.makePlayer(with: MazeHapticPatterns.completion()))
    }

    func startRolling() throws {
        guard let players else { throw Failure.playerUnavailable }
        try players.roll.start(atTime: CHHapticTimeImmediate)
    }

    func stopRolling() throws {
        try players?.roll.stop(atTime: CHHapticTimeImmediate)
    }

    func playCompletion() throws {
        guard let players else { throw Failure.playerUnavailable }
        try players.completion.start(atTime: CHHapticTimeImmediate)
    }

    func stopPlayers() throws {
        try stopRolling()
        try players?.completion.stop(atTime: CHHapticTimeImmediate)
    }

    func shutdown() {
        engine.stoppedHandler = { _ in }
        engine.resetHandler = {}
        try? stopPlayers()
        engine.stop(completionHandler: nil)
        players = nil
    }
}
