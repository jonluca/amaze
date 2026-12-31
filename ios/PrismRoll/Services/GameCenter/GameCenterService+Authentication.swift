@preconcurrency import GameKit
import UIKit

extension GameCenterService {
    func installAuthenticationHandler() {
        status = "Connecting to Game Center…"
        GKLocalPlayer.local.authenticateHandler = { [weak self] controller, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingAuthenticationController = controller
                if controller == nil {
                    if self.presentation?.kind == .authentication { self.presentation = nil }
                    self.acceptAuthenticatedPlayer()
                } else {
                    self.clearAuthenticatedPlayer()
                }
                self.presentPendingController()
            }
        }
    }

    var currentPlayerID: String? {
        guard runtime == .live, GKLocalPlayer.local.isAuthenticated else { return nil }
        let id = GKLocalPlayer.local.gamePlayerID
        return id.isEmpty ? nil : id
    }

    func acceptAuthenticatedPlayer() {
        guard let id = currentPlayerID else { clearAuthenticatedPlayer(); return }
        let alias = GKLocalPlayer.local.displayName
        if player?.id != id {
            player = Player(id: id, alias: alias)
            if let latestSnapshot { ledger.activate(playerID: id, snapshot: latestSnapshot) }
        } else {
            player?.alias = alias
        }
        status = "Connected to Game Center."
        beginSynchronization()
    }

    func clearAuthenticatedPlayer() {
        player = nil
        status = signedOutMessage
        if presentation?.kind == .dashboard { presentation = nil }
    }
}
