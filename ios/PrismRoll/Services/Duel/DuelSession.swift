struct DuelSession {
    let id: String
    let seed: Int
    let localID: String
    let opponentID: String
    let hostID: String
    var started = false
    var winnerID: String?
    var localPainted = 0
    var opponentPainted = 0
    var total = 0
    var localMoves = 0
    var opponentMoves = 0

    var isHost: Bool { localID == hostID }

    func accepts(painted: Int, total: Int, moves: Int) -> Bool {
        started && winnerID == nil && (self.total == 0 || self.total == total)
            && (1...400).contains(total) && (1...total).contains(painted) && (0...1_000_000).contains(moves)
    }
}
