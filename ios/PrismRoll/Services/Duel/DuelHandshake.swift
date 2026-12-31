/// The matchmaking group and wire handshake identify the same maze generator.
enum DuelHandshake {
    case waiting, compatible, rejected

    static let version = 3

    /// A rejected connection cannot be revived by later packets.
    mutating func accepts(_ message: DuelMessage) -> Bool {
        guard self != .rejected else { return false }
        if case .hello(let version) = message {
            self = version == Self.version ? .compatible : .rejected
        } else if self == .waiting {
            self = .rejected
        }
        return self == .compatible
    }
}
