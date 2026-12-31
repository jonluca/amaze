/// Only scalar event fields cross the Firebase boundary. Revenue has its own typed API.
enum AnalyticsValue: Sendable {
    case text(String), count(Int)

    var value: Any {
        switch self {
        case .text(let text): text
        case .count(let count): count
        }
    }
}
