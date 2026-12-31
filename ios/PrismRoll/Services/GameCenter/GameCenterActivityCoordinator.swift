import Combine
@preconcurrency import GameKit

/// Queue a Games launch until the app can safely change play context.
@MainActor
final class GameCenterActivityCoordinator: NSObject, ObservableObject {
    // Bind the iOS 26 methods when GameKit supplies the activity. Older systems
    // can store this value without referencing an unavailable framework type.
    private struct Activity {
        let destination: GameCenterActivityDestination
        let start, pause, resume, end: () -> Void
        var playing = true
    }

    @Published private var pending: Activity?
    private var active: Activity?
    private var registered = false
    var pendingDestination: GameCenterActivityDestination? { pending?.destination }

    func start() {
        guard #available(iOS 26.0, *), GameCenterRuntime.current == .live, !registered else { return }
        // Register before authentication to receive cold launches.
        GKLocalPlayer.local.register(self)
        registered = true
    }

    func setAuthenticated(_ authenticated: Bool) {
        guard !authenticated else { start(); return }
        pending?.end()
        pending = nil
        finish()
    }

    @available(iOS 26.0, *)
    func receive(_ activity: GKGameActivity) -> Bool {
        guard registered, GKLocalPlayer.local.isAuthenticated,
              let destination = GameCenterActivityDestination(identifier: activity.activityDefinition.identifier)
        else { return false }
        pending?.end()
        pending = Activity(destination: destination, start: activity.start, pause: activity.pause,
                           resume: activity.resume, end: activity.end)
        return true
    }

    func didLaunchPendingActivity() {
        guard let pending else { return }
        finish()
        active = pending
        self.pending = nil
        pending.start()
    }

    func setPlaying(_ playing: Bool) {
        guard let active, active.playing != playing else { return }
        self.active?.playing = playing
        if playing { active.resume() } else { active.pause() }
    }

    func setContext(_ session: GameStore.Session, mode: GameMode) {
        let current: GameCenterActivityDestination? = switch (session, mode) {
        case (.daily, _): .daily
        case (.solo, .endless): .classic
        case (.solo, .timed): .timeRush
        case (.solo, .challenge), (.duel, _): nil
        }
        if active?.destination != current { finish() }
    }

    func finish() {
        active?.end()
        active = nil
    }
}
