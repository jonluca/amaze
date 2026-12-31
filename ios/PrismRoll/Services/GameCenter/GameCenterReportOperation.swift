enum GameCenterReportOperation: Equatable, Sendable {
    case achievement(id: String, percent: Double, showBanner: Bool)
    case leaderboard(id: String, score: Int)

    var resourceKey: String {
        switch self {
        case .achievement(let id, _, _), .leaderboard(let id, _): id
        }
    }
}
