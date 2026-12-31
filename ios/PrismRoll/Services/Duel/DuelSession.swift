struct DuelSession {
    enum Player { case local, opponent }
    enum Phase: Equatable { case ready, playing, finished(Player) }

    let id: String
    let seed: Int
    let localID: String
    let opponentID: String
    var phase = Phase.ready
    private(set) var progress: [Player: (painted: Int, moves: Int)] = [:]
    private(set) var total = 0

    var isHost: Bool { localID < opponentID }

    var opponentProgress: Double {
        guard let opponent = progress[.opponent] else { return 0 }
        return Double(opponent.painted) / Double(total)
    }

    func completed(_ player: Player) -> Bool {
        phase == .playing && progress[player]?.painted == total
    }

    @discardableResult
    mutating func record(_ player: Player, painted: Int, total: Int, moves: Int) -> Bool {
        let previous = progress[player] ?? (painted: 0, moves: 0)
        guard phase == .playing, self.total == 0 || self.total == total,
              (1...400).contains(total), (1...total).contains(painted), (0...1_000_000).contains(moves),
              painted >= previous.painted, moves >= previous.moves else { return false }
        self.total = total
        progress[player] = (painted, moves)
        return true
    }
}
