enum GameCenterAchievement: String, CaseIterable, Codable, Identifiable, Sendable {
    case firstMaze = "first_maze"
    case classic25 = "classic_25"
    case classic100 = "classic_100"
    case classic500 = "classic_500"
    case perfect1 = "perfect_1"
    case perfect25 = "perfect_25"
    case perfect100 = "perfect_100"
    case limited25 = "limited_25"
    case rush10 = "rush_10"
    case daily1 = "daily_1"
    case daily7 = "daily_7"
    case coins100 = "coins_100"

    var id: String { "com.jonluca.prismroll.achievement.\(rawValue)" }

    var title: String { goal.title }
    var points: Int { goal.points }
    var target: Int { goal.target }
    var unachievedDescription: String { goal.before }
    var achievedDescription: String { goal.after }

    private var goal: (title: String, points: Int, target: Int, before: String, after: String,
                       count: KeyPath<GameCenterProgressSnapshot, Int>) {
        switch self {
        case .firstMaze: ("First Light", 10, 1, "Complete your first Classic maze.",
                          "You completed your first Classic maze.", \.classicCompleted)
        case .classic25: ("Finding Flow", 25, 25, "Complete 25 different Classic mazes.",
                          "You completed 25 different Classic mazes.", \.classicCompleted)
        case .classic100: ("Maze Voyager", 50, 100, "Complete 100 different Classic mazes.",
                           "You completed 100 different Classic mazes.", \.classicCompleted)
        case .classic500: ("Prism Master", 100, 500, "Complete 500 different Classic mazes.",
                           "You completed 500 different Classic mazes.", \.classicCompleted)
        case .perfect1: ("Perfect Line", 15, 1, "Earn a Perfect solve on a regular level.",
                         "You earned your first Perfect solve.", \.perfectCompleted)
        case .perfect25: ("Pure Precision", 50, 25, "Earn Perfect solves on 25 different regular levels.",
                          "You earned Perfect solves on 25 different regular levels.", \.perfectCompleted)
        case .perfect100: ("Flawless Form", 100, 100, "Earn Perfect solves on 100 different regular levels.",
                           "You earned Perfect solves on 100 different regular levels.", \.perfectCompleted)
        case .limited25: ("Move Maestro", 50, 25, "Complete 25 different Limited Moves levels.",
                          "You completed 25 different Limited Moves levels.", \.limitedCompleted)
        case .rush10: ("Against the Clock", 50, 10, "Complete 10 different Time Rush rounds.",
                       "You completed 10 different Time Rush rounds.", \.rushCompleted)
        case .daily1: ("Daily Spark", 15, 1, "Complete your first daily maze.",
                       "You completed your first daily maze.", \.dailyCompleted)
        case .daily7: ("Daily Explorer", 50, 7, "Complete 7 different daily mazes. Consecutive days are not required.",
                       "You completed 7 different daily mazes.", \.dailyCompleted)
        case .coins100: ("Pocketful of Prisms", 35, 100, "Pick up 100 coins inside mazes.",
                         "You picked up 100 coins inside mazes.", \.mazeCoinsCollected)
        }
    }

    func progress(in snapshot: GameCenterProgressSnapshot) -> Int {
        max(0, snapshot[keyPath: goal.count])
    }

    func percentComplete(in snapshot: GameCenterProgressSnapshot) -> Double {
        Double(min(target, progress(in: snapshot))) / Double(target) * 100
    }
}
