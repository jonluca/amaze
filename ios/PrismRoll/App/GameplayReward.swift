enum GameplayReward: String {
    case hint, extraTime, extraMoves, skip

    enum Source: String { case free, testFlight = "testflight", video = "rewarded_video" }

    typealias Grant = @MainActor (Source) -> Void

    var button: (title: String, icon: String, action: String) {
        switch self {
        case .hint: ("Hint", "lightbulb.fill", "Show hint")
        case .extraTime: ("+30 seconds", "timer", "Add 30 seconds")
        case .extraMoves: ("+3 moves", "scope", "Add 3 moves")
        case .skip: ("Skip level", "forward.end", "Skip this level")
        }
    }
}
