enum GameCenterLeaderboard: String, CaseIterable, Codable, Identifiable, Sendable {
    case classicCompleted = "classic_completed"
    case perfectCompleted = "perfect_completed"
    case limitedCompleted = "limited_completed"
    case rushCompleted = "rush_completed"
    case dailyCompleted = "daily_completed"

    var id: String { "com.jonluca.prismroll.leaderboard.\(rawValue)" }

    var title: String { board.title }

    private var board: (title: String, count: KeyPath<GameCenterProgressSnapshot, Int>) {
        switch self {
        case .classicCompleted: ("Classic Mazes Completed", \.classicCompleted)
        case .perfectCompleted: ("Perfect Mazes", \.perfectCompleted)
        case .limitedCompleted: ("Limited Moves Completed", \.limitedCompleted)
        case .rushCompleted: ("Time Rush Completed", \.rushCompleted)
        case .dailyCompleted: ("Daily Mazes Completed", \.dailyCompleted)
        }
    }

    func score(in snapshot: GameCenterProgressSnapshot) -> Int {
        max(0, snapshot[keyPath: board.count])
    }
}
