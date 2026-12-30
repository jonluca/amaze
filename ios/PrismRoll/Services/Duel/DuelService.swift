import Combine
@preconcurrency import GameKit

/// A real two-player Game Center race. Single-player gameplay never depends on this service.
@MainActor
final class DuelService: NSObject, ObservableObject {
    @Published private(set) var status = "Sign in to Game Center to race a friend."
    @Published private(set) var isMatching = false
    @Published private(set) var opponentName = "Opponent"
    @Published private(set) var opponentProgress = 0.0
    @Published private(set) var matchID: String?
    @Published private(set) var didWin: Bool?

    var onStart: ((Int, String) -> Void)?
    private var currentMatch: GKMatch?
    private var matchmakingController: GKMatchmakerViewController?
    private var session: DuelSession?
    private var handshake = DuelHandshake()
    private var listeningForInvites = false

    var isPlaying: Bool { matchID != nil && didWin == nil }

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
        // Change this when the level generator or wire protocol changes.
        request.playerGroup = DuelHandshake.version
        guard let controller = GKMatchmakerViewController(matchRequest: request) else {
            status = "Game Center matchmaking is unavailable."
            return
        }
        presentMatchmaker(controller)
    }

    func cancel() {
        let wasActive = isMatching || isPlaying
        disconnect()
        status = wasActive ? "Duel ended. Your solo progress is saved." : "Ready for a new match."
    }

    func sendProgress(painted: Int, total: Int, moves: Int) {
        guard var state = session, state.accepts(painted: painted, total: total, moves: moves),
              painted >= state.localPainted, moves >= state.localMoves else { return }
        state.total = total
        state.localPainted = painted
        state.localMoves = moves
        session = state
        send(.progress(id: state.id, painted: painted, total: total, moves: moves))
    }

    func submitCompletion() {
        guard let state = session, state.started, state.winnerID == nil,
              state.total > 0, state.localPainted == state.total else { return }
        if state.isHost { resolveWinner(state.localID) }
        else if send(.finish(id: state.id)) { status = "Maze complete — waiting for the result…" }
    }

    func receive(_ data: Data, senderID: String, matchIdentity: ObjectIdentifier) {
        guard let match = currentMatch, ObjectIdentifier(match) == matchIdentity, match.players.count == 1,
              match.players.first?.gamePlayerID == senderID,
              data.count <= 1_024,
              let message = try? JSONDecoder().decode(DuelMessage.self, from: data) else { return }
        let wasCompatible = handshake.isCompatible
        guard handshake.accepts(message) else {
            endWithError("Both players need a compatible version of Prism Roll.")
            return
        }
        switch message {
        case .hello:
            // Each side acknowledges its first compatible hello once. This
            // also reaches a peer whose delegate missed the initial greeting.
            if !wasCompatible, !send(.hello(version: DuelHandshake.version)) { return }
            prepareHostSession()
        case .setup(let id, let proposedSeed):
            receiveSetup(id: id, proposedSeed: proposedSeed, from: senderID)
        case .ready(let id):
            guard let state = session, state.id == id, state.isHost, !state.started else { return }
            if send(.start(id: id)) { startRound() }
        case .start(let id):
            guard let state = session, state.id == id, !state.isHost,
                  state.hostID == senderID else { return }
            startRound()
        case .progress(let id, let painted, let total, let moves):
            receiveProgress(id: id, painted: painted, total: total, moves: moves)
        case .finish(let id):
            guard let state = session, state.id == id, state.isHost, state.started,
                  state.total > 0, state.opponentPainted == state.total else { return }
            resolveWinner(senderID)
        case .result(let id, let winner):
            guard let state = session, state.id == id, !state.isHost, state.started,
                  state.hostID == senderID,
                  winner == state.localID || winner == state.opponentID else { return }
            finish(winner: winner)
        }
    }

    func accept(_ match: GKMatch, from controller: GKMatchmakerViewController) {
        guard matchmakingController === controller else { match.disconnect(); return }
        controller.dismiss(animated: true)
        matchmakingController = nil
        guard match.players.count == 1, match.expectedPlayerCount == 0,
              match.players[0].gamePlayerID != GKLocalPlayer.local.gamePlayerID else {
            match.disconnect()
            endWithError("A two-player match could not be established.")
            return
        }
        handshake = DuelHandshake()
        currentMatch = match
        match.delegate = self
        opponentName = match.players[0].displayName
        status = "Preparing the same maze for both players…"
        send(.hello(version: DuelHandshake.version))
    }

    func matchmakingEnded(_ controller: GKMatchmakerViewController, error: Error?) {
        guard matchmakingController === controller else { return }
        endWithError(error == nil ? "Matchmaking cancelled." : "Game Center could not find a match. Try again.")
    }

    func peerDisconnected(id: String, matchIdentity: ObjectIdentifier) {
        guard let match = currentMatch, ObjectIdentifier(match) == matchIdentity,
              match.players.contains(where: { $0.gamePlayerID == id })
                || id == session?.opponentID else { return }
        endWithError("Your opponent disconnected. No result was awarded.")
    }

    func connectionFailed(matchIdentity: ObjectIdentifier) {
        guard let match = currentMatch, ObjectIdentifier(match) == matchIdentity else { return }
        endWithError("The duel connection was interrupted. Try a new match.")
    }

    func acceptedInvite(_ invite: GKInvite) {
        guard !isMatching, !isPlaying else { return }
        guard invite.playerGroup == UInt(DuelHandshake.version) else {
            status = "Both players need a compatible version of Prism Roll."
            return
        }
        guard let controller = GKMatchmakerViewController(invite: invite) else { return }
        presentMatchmaker(controller)
    }

    private func presentMatchmaker(_ controller: GKMatchmakerViewController) {
        guard let presenter = DuelPresenter.activeController else {
            status = "Return to the app to find a match."
            return
        }
        disconnect()
        matchmakingController = controller
        controller.matchmakerDelegate = self
        isMatching = true
        status = "Finding another player…"
        presenter.present(controller, animated: true)
    }

    private func prepareHostSession() {
        guard handshake.isCompatible, let match = currentMatch, let opponent = match.players.first else { return }
        let local = GKLocalPlayer.local.gamePlayerID
        let host = min(local, opponent.gamePlayerID)
        guard host == local else { return }
        if session == nil {
            session = DuelSession(id: UUID().uuidString, seed: Int.random(in: 1...1_000_000),
                localID: local, opponentID: opponent.gamePlayerID, hostID: host)
        }
        guard let state = session, !state.started else { return }
        send(.setup(id: state.id, seed: state.seed))
    }

    private func receiveSetup(id: String, proposedSeed: Int, from sender: String) {
        let local = GKLocalPlayer.local.gamePlayerID
        guard UUID(uuidString: id) != nil, (1...1_000_000).contains(proposedSeed),
              sender == min(local, sender), sender != local else { return }
        if let existing = session {
            guard existing.id == id, existing.seed == proposedSeed, !existing.started else { return }
        } else {
            session = DuelSession(id: id, seed: proposedSeed, localID: local, opponentID: sender, hostID: sender)
        }
        send(.ready(id: id))
    }

    private func startRound() {
        guard handshake.isCompatible, var state = session, !state.started else { return }
        state.started = true
        session = state
        matchID = state.id
        isMatching = false
        status = "Paint every corridor before \(opponentName)."
        onStart?(state.seed, state.id)
    }

    private func receiveProgress(id: String, painted: Int, total: Int, moves: Int) {
        guard var state = session, state.id == id, state.accepts(painted: painted, total: total, moves: moves),
              painted >= state.opponentPainted, moves >= state.opponentMoves else { return }
        state.total = total
        state.opponentPainted = painted
        state.opponentMoves = moves
        session = state
        opponentProgress = Double(painted) / Double(total)
    }

    private func resolveWinner(_ winner: String) {
        guard let state = session, state.isHost, state.winnerID == nil else { return }
        if send(.result(id: state.id, winner: winner)) { finish(winner: winner) }
    }

    private func finish(winner: String) {
        guard var state = session, state.winnerID == nil else { return }
        state.winnerID = winner
        session = state
        didWin = winner == state.localID
        status = didWin == true ? "You won the duel!" : "\(opponentName) finished first."
        // Keep the connection until the player leaves so a reliable result can arrive.
    }

    @discardableResult
    private func send(_ message: DuelMessage) -> Bool {
        guard let match = currentMatch, let data = try? JSONEncoder().encode(message), data.count <= 1_024 else { return false }
        do {
            try match.sendData(toAllPlayers: data, with: .reliable)
            return true
        } catch {
            endWithError("The duel connection was interrupted. Try a new match.")
            return false
        }
    }

    private func endWithError(_ message: String) {
        // A late disconnect cannot revoke a result already shown to the player.
        disconnect(keepingResult: didWin != nil)
        if didWin == nil { status = message }
    }

    private func disconnect(keepingResult: Bool = false) {
        matchmakingController?.matchmakerDelegate = nil
        matchmakingController?.dismiss(animated: true)
        matchmakingController = nil
        GKMatchmaker.shared().cancel()
        currentMatch?.delegate = nil
        currentMatch?.disconnect()
        currentMatch = nil
        session = nil
        handshake = DuelHandshake()
        isMatching = false
        guard !keepingResult else { return }
        opponentName = "Opponent"
        opponentProgress = 0
        matchID = nil
        didWin = nil
    }
}
