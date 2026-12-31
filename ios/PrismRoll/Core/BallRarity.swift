enum BallRarity: String, CaseIterable, Codable, Identifiable, Sendable {
    case common, uncommon, rare, epic, legendary, mythic

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var hex: String { badge.hex }
    var symbol: String { badge.symbol }

    private var badge: (hex: String, symbol: String) {
        switch self {
        case .common: ("AAB7CC", "circle.fill")
        case .uncommon: ("79DEAB", "leaf.fill")
        case .rare: ("73BBFF", "diamond.fill")
        case .epic: ("C29AFF", "sparkles")
        case .legendary: ("FFD16E", "crown.fill")
        case .mythic: ("FF8EC5", "sparkle")
        }
    }
}
