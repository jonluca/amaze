enum MoveDirection: String, CaseIterable, Codable, Sendable {
    case up, down, left, right

    /// Stable index shared by the slide graph, packed proofs and native optimizer.
    var slot: Int { step.slot }
    var opposite: MoveDirection { step.reverse }
    var rowDelta: Int { step.row }
    var columnDelta: Int { step.column }
    var challengeCode: Character { step.code }

    private var step: (row: Int, column: Int, reverse: MoveDirection, code: Character, slot: Int) {
        switch self {
        case .up: (-1, 0, .down, "U", 0)
        case .down: (1, 0, .up, "D", 1)
        case .left: (0, -1, .right, "L", 2)
        case .right: (0, 1, .left, "R", 3)
        }
    }
}
