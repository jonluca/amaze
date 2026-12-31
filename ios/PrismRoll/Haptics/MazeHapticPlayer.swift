/// Owns gameplay intent. Hardware preparation never runs on the swipe path.
@MainActor
final class MazeHapticPlayer {
    private enum Playback { case idle, rolling, completed }

    private let output: any MazeHapticOutput
    private var enabled = true
    private var active = false
    private var playback = Playback.idle
    private var canPlay: Bool { enabled && active && playback != .completed }

    init(output: (any MazeHapticOutput)? = nil) {
        self.output = output ?? CoreMazeHapticOutput()
        // Only a new motion frame can resume an interrupted roll.
        self.output.onInterruption = { [weak self] in self?.endRoll() }
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled { prepare() } else { suspend() }
    }

    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        if active { prepare() } else { suspend() }
    }

    func prepare() {
        if enabled && active { output.prepare() }
    }

    func setRolling(_ rolling: Bool) {
        guard canPlay, rolling != (playback == .rolling) else { return }
        playback = rolling ? .rolling : .idle
        output.setRolling(rolling)
    }

    func playCompletion() {
        guard canPlay else { return }
        playback = .completed
        output.setRolling(false)
        output.playCompletion()
    }

    func playStep() {
        if canPlay { output.playStep() }
    }

    func reset() {
        playback = .idle
        output.stop()
    }

    func stop() {
        active = false
        suspend()
    }

    private func endRoll() {
        if playback == .rolling { playback = .idle }
    }

    private func suspend() {
        endRoll()
        output.suspend()
    }
}
