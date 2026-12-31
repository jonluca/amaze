import Combine
@preconcurrency import GameKit
import Network
import UIKit

@MainActor
final class GameCenterService: NSObject, ObservableObject {
    struct Player {
        let id: String
        var alias: String
        var achievements = GameCenterReportLedger.Achievements.deferred
    }

    @Published var player: Player? {
        didSet {
            guard player?.id != oldValue?.id else { return }
            reporting?.cancel()
            reporting = nil
        }
    }
    @Published var reporting: Task<Void, Never>?
    @Published var status = "Sign in to Game Center to share your achievements and scores."
    @Published var presentation: GameCenterPresentation? {
        didSet {
            if oldValue != nil && presentation == nil { presentationAwaitingDismissal = true }
        }
    }

    var authenticated: Bool { playerAlias != nil }
    var playerAlias: String? { started && runtime == .authenticatedFixture ? "Prism Player" : player?.alias }
    var isSyncing: Bool { reporting != nil }

    let runtime: GameCenterRuntime
    private let persistence: GameCenterReportPersistence
    var ledger: GameCenterReportLedger { didSet { persistence.save(ledger) } }
    var latestSnapshot: GameCenterProgressSnapshot?
    private var started = false
    var presentationAllowed = false
    var presentationAwaitingDismissal = false
    var pendingAuthenticationController: UIViewController?
    var pendingDashboard: GameCenterDashboardDestination?
    private var reachability: NWPathMonitor?

    init(persistence: GameCenterReportPersistence = GameCenterReportPersistence(),
         runtime: GameCenterRuntime = .current) {
        self.persistence = persistence
        self.runtime = runtime
        ledger = runtime == .live ? persistence.load() : GameCenterReportLedger()
        super.init()
    }

    deinit { reachability?.cancel() }

    func start() {
        guard !started else { return }
        started = true
        guard runtime == .live else {
            status = authenticated ? "Connected to Game Center." : signedOutMessage
            return
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
        monitor.start(queue: DispatchQueue(label: "com.jonluca.prismroll.gamecenter.reachability"))
        reachability = monitor
        installAuthenticationHandler()
    }

    func observe(_ snapshot: GameCenterProgressSnapshot) {
        guard latestSnapshot != snapshot else { return }
        latestSnapshot = snapshot
        guard let player else { return }
        guard currentPlayerID == player.id else { refresh(); return }
        ledger.activate(playerID: player.id, snapshot: snapshot, allowBanners: player.achievements == .withBanners)
        beginSynchronization()
    }

    /// Foregrounding and reachability retry reports without reopening a dismissed sign-in.
    func refresh() {
        guard started, runtime == .live, authenticated || GKLocalPlayer.local.isAuthenticated else { return }
        acceptAuthenticatedPlayer()
    }

    func retry() {
        guard started else { start(); return }
        if runtime == .live && GKLocalPlayer.local.isAuthenticated { acceptAuthenticatedPlayer(); return }
        guard runtime != .authenticatedFixture else { return }
        if pendingAuthenticationController == nil && presentation?.kind != .authentication { clearAuthenticatedPlayer() }
        presentPendingController()
    }

    func setPresentationAllowed(_ allowed: Bool) {
        presentationAllowed = allowed
        if allowed { presentPendingController() }
    }

    func showDashboard(_ destination: GameCenterDashboardDestination) {
        pendingDashboard = destination
        if !authenticated { retry() }
        presentPendingController()
    }

    func presentationDidDismiss() {
        presentation = nil
        presentationAwaitingDismissal = false
        presentPendingController()
    }

    let signedOutMessage = "Open Settings → Game Center to sign in, then return to Prism Roll. Your solo progress is saved."
}
