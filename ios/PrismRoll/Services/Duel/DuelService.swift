import Combine
@preconcurrency import GameKit

/// A real two-player Game Center race. Single-player gameplay never depends on this service.
@MainActor
final class DuelService: NSObject, ObservableObject {
    private enum Connection {
        case idle, searching(GKMatchmakerViewController), connected(GKMatch, peerID: String)
    }

    private static let incompatible = "Both players need a compatible version of Prism Roll."
    private static let interrupted = "The duel connection was interrupted. Try a new match."

    @Published private(set) var status = "Sign in to Game Center to race a friend."
    @Published private(set) var opponentName = "Opponent"
    @Published private var connection = Connection.idle
    @Published private var session: DuelSession?
    private var handshake = DuelHandshake.waiting
    private var listeningForInvites = false
    var onStart: ((Int) -> Void)?

    var opponentProgress: Double { session?.opponentProgress ?? 0 }
    var matchID: String? { session?.phase == .ready ? nil : session?.id }
    var isPlaying: Bool { session?.phase == .playing }
    var isMatching: Bool {
        if case .idle = connection { return false }
        return matchID == nil
    }
    var didWin: Bool? {
        guard case .finished(let winner) = session?.phase else { return nil }
        return winner == .local
    }

    func findMatch() {
        guard !isMatching, !isPlaying else { return }
        guard GKLocalPlayer.local.isAuthenticated else {
            status = "Sign in to Game Center, then choose Find match."
            return
        }
        // GameCenterService owns the single authentication handler.
        if !listeningForInvites {
            GKLocalPlayer.local.register(self)
            listeningForInvites = true
        }
        let request = GKMatchRequest()
        request.minPlayers = 2
        request.maxPlayers = 2
        request.playerGroup = DuelHandshake.version
        guard let controller = GKMatchmakerViewController(matchRequest: request) else {
            status = "Game Center matchmaking is unavailable."
            return
        }
        presentMatchmaker(controller)
    }

    func cancel() {
        status = isMatching || isPlaying ? "Duel ended. Your solo progress is saved." : "Ready for a new match."
        disconnect()
    }

    func sendProgress(painted: Int, total: Int, moves: Int) {
        guard let id = session?.id, session?.record(.local, painted: painted, total: total, moves: moves) == true else { return }
        send(.progress(id: id, painted: painted, total: total, moves: moves))
    }

    func submitCompletion() {
        guard let session, session.completed(.local) else { return }
        if session.isHost { finish(.local) }
        else if send(.finish(id: session.id)) { status = "Maze complete — waiting for the result…" }
    }

    func receive(_ data: Data, senderID: String, matchIdentity: ObjectIdentifier) {
        guard case let .connected(match, peer) = connection, ObjectIdentifier(match) == matchIdentity,
              peer == senderID, match.players.count == 1, data.count <= 1_024,
              let message = try? JSONDecoder().decode(DuelMessage.self, from: data) else { return }
        let wasCompatible = handshake == .compatible
        guard handshake.accepts(message) else { disconnect(Self.incompatible); return }
        let local = session?.localID ?? GKLocalPlayer.local.gamePlayerID
        switch message {
        case .hello:
            // Acknowledge once in case the peer's delegate missed our initial greeting.
            if !wasCompatible, !send(.hello(version: DuelHandshake.version)) { return }
            guard local < senderID, matchID == nil else { return }
            let round = session ?? DuelSession(id: UUID().uuidString, seed: Int.random(in: 1...1_000_000),
                                               localID: local, opponentID: senderID)
            session = round
            send(.setup(id: round.id, seed: round.seed))
        case .setup(let id, let seed):
            guard senderID < local, UUID(uuidString: id) != nil, (1...1_000_000).contains(seed),
                  matchID == nil else { return }
            if let session, session.id != id || session.seed != seed { return }
            session = DuelSession(id: id, seed: seed, localID: local, opponentID: senderID)
            send(.ready(id: id))
        case .ready(let id):
            startRound(id, asHost: true)
        case .start(let id):
            startRound(id, asHost: false)
        case .progress(let id, let painted, let total, let moves):
            guard id == matchID else { return }
            session?.record(.opponent, painted: painted, total: total, moves: moves)
        case .finish(let id):
            guard let session, session.id == id, session.isHost, session.completed(.opponent) else { return }
            finish(.opponent)
        case .result(let id, let winner):
            guard let session, session.id == id, !session.isHost,
                  winner == session.localID || winner == session.opponentID else { return }
            finish(winner == session.localID ? .local : .opponent)
        }
    }

    func accept(_ match: GKMatch, from controller: GKMatchmakerViewController) {
        guard case .searching(let active) = connection, active === controller else { match.disconnect(); return }
        guard match.players.count == 1, match.expectedPlayerCount == 0, let peer = match.players.first,
              peer.gamePlayerID != GKLocalPlayer.local.gamePlayerID else {
            match.disconnect()
            disconnect("A two-player match could not be established.")
            return
        }
        controller.dismiss(animated: true)
        connection = .connected(match, peerID: peer.gamePlayerID)
        match.delegate = self
        opponentName = peer.displayName
        status = "Preparing the same maze for both players…"
        send(.hello(version: DuelHandshake.version))
    }

    func matchmakingEnded(_ controller: GKMatchmakerViewController, error: Error?) {
        guard case .searching(let active) = connection, active === controller else { return }
        disconnect(error == nil ? "Matchmaking cancelled." : "Game Center could not find a match. Try again.")
    }

    func connectionFailed(matchIdentity: ObjectIdentifier, peer: String? = nil) {
        guard case let .connected(match, peerID) = connection, ObjectIdentifier(match) == matchIdentity,
              peer == nil || peer == peerID else { return }
        disconnect(peer == nil ? Self.interrupted : "Your opponent disconnected. No result was awarded.")
    }

    func acceptedInvite(_ invite: GKInvite) {
        guard !isMatching, !isPlaying else { return }
        guard invite.playerGroup == UInt(DuelHandshake.version) else { status = Self.incompatible; return }
        guard let controller = GKMatchmakerViewController(invite: invite) else { return }
        presentMatchmaker(controller)
    }

    private func presentMatchmaker(_ controller: GKMatchmakerViewController) {
        guard let presenter = DuelPresenter.activeController else {
            status = "Return to the app to find a match."
            return
        }
        disconnect()
        connection = .searching(controller)
        controller.matchmakerDelegate = self
        status = "Finding another player…"
        presenter.present(controller, animated: true)
    }

    private func startRound(_ id: String, asHost: Bool) {
        guard let round = session, round.id == id, round.phase == .ready, round.isHost == asHost else { return }
        if asHost, !send(.start(id: id)) { return }
        session?.phase = .playing
        status = "Paint every corridor before \(opponentName)."
        onStart?(round.seed)
    }

    private func finish(_ winner: DuelSession.Player) {
        guard let round = session, round.phase == .playing else { return }
        let winnerID = winner == .local ? round.localID : round.opponentID
        if round.isHost, !send(.result(id: round.id, winner: winnerID)) { return }
        session?.phase = .finished(winner)
        status = winner == .local ? "You won the duel!" : "\(opponentName) finished first."
    }

    @discardableResult
    private func send(_ message: DuelMessage) -> Bool {
        guard case .connected(let match, _) = connection,
              let data = try? JSONEncoder().encode(message), data.count <= 1_024 else { return false }
        do {
            try match.sendData(toAllPlayers: data, with: .reliable)
            return true
        } catch {
            disconnect(Self.interrupted)
            return false
        }
    }

    private func disconnect(_ failure: String? = nil) {
        switch connection {
        case .searching(let controller):
            controller.matchmakerDelegate = nil
            controller.dismiss(animated: true)
        case .connected(let match, _):
            match.delegate = nil
            match.disconnect()
        case .idle: break
        }
        GKMatchmaker.shared().cancel()
        connection = .idle
        handshake = DuelHandshake.waiting
        // A late disconnect cannot revoke a result already shown to the player.
        if let failure {
            guard didWin == nil else { return }
            status = failure
        }
        opponentName = "Opponent"
        session = nil
    }
}
