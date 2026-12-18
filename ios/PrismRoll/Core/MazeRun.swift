struct MazeRun: Codable, Equatable, Sendable {
    let level: MazeLevel
    private(set) var position: GridCell
    private(set) var painted: Set<GridCell>
    private(set) var moves: Int
    private(set) var extraMovesGranted: Int
    private var hintRoute: [MoveDirection]
    private(set) var hintIsOptimal = false
    // A deviation can only increase the shortest achievable total. Keep the
    // last proof while the new state is being solved, even across fast swipes.
    private(set) var lastProvenTotalMoves: Int?
    private var undoSteps: [UndoStep] = []

    /// Only the tiles first painted by this swipe need to be cleared. Keep
    /// hints in memory for instant feedback, but never trust a saved proof.
    private struct UndoStep: Codable, Equatable, Sendable {
        let start: GridCell
        let newPaint: [GridCell]
        var hintRoute: [MoveDirection] = []
        var hintIsOptimal = false
        var lastProvenTotalMoves: Int?

        private enum CodingKeys: String, CodingKey { case start, newPaint }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.start == rhs.start && lhs.newPaint == rhs.newPaint
        }
    }

    private enum CodingKeys: String, CodingKey {
        case level, position, painted, moves, extraMovesGranted, hintRoute, undoSteps
    }

    init(level: MazeLevel) {
        self.level = level
        position = level.start
        painted = [level.start]
        moves = 0
        extraMovesGranted = 0
        hintRoute = level.solution
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        level = try values.decode(MazeLevel.self, forKey: .level)
        position = try values.decode(GridCell.self, forKey: .position)
        painted = try values.decode(Set<GridCell>.self, forKey: .painted)
        moves = try values.decode(Int.self, forKey: .moves)
        extraMovesGranted = max(0, try values.decodeIfPresent(Int.self, forKey: .extraMovesGranted) ?? 0)
        undoSteps = try values.decodeIfPresent([UndoStep].self, forKey: .undoSteps) ?? []
        hintRoute = try values.decodeIfPresent([MoveDirection].self, forKey: .hintRoute)
            ?? MazeSolver.coveringRoute(openCells: level.openCells, position: position, painted: painted)
            ?? []
    }

    var isComplete: Bool { painted == level.openCells }
    var isFailed: Bool { !isComplete && remainingMoves == 0 }
    var effectiveMoveLimit: Int? {
        level.moveLimit.map { base in
            let sum = base.addingReportingOverflow(extraMovesGranted)
            return sum.overflow ? Int.max : sum.partialValue
        }
    }
    var remainingMoves: Int? { effectiveMoveLimit.map { max(0, $0 - moves) } }
    var collectedCoinCells: Set<GridCell> { painted.intersection(level.coinCells) }
    var hintDirection: MoveDirection? { isComplete || isFailed ? nil : hintRoute.first }

    /// A false value means useful guidance remains, but the challenge budget may not suffice.
    var hintIsGuaranteed: Bool {
        !isFailed && (remainingMoves.map { hintRoute.count <= $0 } ?? true)
    }

    /// The app owns ad eligibility. A rewarded allowance can revive a failed move challenge.
    @discardableResult
    mutating func grantExtraMoves(count: Int) -> Bool {
        guard count > 0, !isComplete, let limit = effectiveMoveLimit else { return false }
        let granted = min(count, Int.max - limit)
        guard granted > 0 else { return false }
        extraMovesGranted += granted
        return true
    }

    @discardableResult
    mutating func move(_ direction: MoveDirection, recomputeFallbackHint: Bool = true,
                       recordUndo: Bool = false) -> [GridCell] {
        guard !isComplete, !isFailed else { return [] }
        let cells = MazeSolver.path(from: position, direction: direction, in: level.openCells)
        guard let destination = cells.last else { return [] }
        if recordUndo {
            undoSteps.append(UndoStep(start: position, newPaint: cells.filter { !painted.contains($0) },
                                      hintRoute: hintRoute, hintIsOptimal: hintIsOptimal,
                                      lastProvenTotalMoves: lastProvenTotalMoves))
        } else if !undoSteps.isEmpty {
            undoSteps.removeAll()
        }
        position = destination
        painted.formUnion(cells)
        moves += 1
        if hintRoute.first == direction {
            hintRoute.removeFirst()
        } else {
            hintIsOptimal = false
            hintRoute = recomputeFallbackHint ? (MazeSolver.coveringRoute(
                openCells: level.openCells, position: position, painted: painted
            ) ?? []) : []
        }
        if isComplete {
            hintRoute.removeAll()
            undoSteps.removeAll()
        }
        return cells
    }

    var canUndo: Bool { moves > 0 && !undoSteps.isEmpty && !isComplete }

    @discardableResult
    mutating func undo() -> Bool {
        guard canUndo, let step = undoSteps.popLast() else { return false }
        position = step.start
        painted.subtract(step.newPaint)
        moves -= 1
        hintRoute = step.hintRoute
        hintIsOptimal = step.hintIsOptimal
        lastProvenTotalMoves = step.lastProvenTotalMoves
        return true
    }

    /// Install only routes returned by a proved optimizer result. Legality is
    /// checked here; proving minimality remains the native solver's responsibility.
    @discardableResult
    mutating func installOptimalRoute(_ route: [MoveDirection]) -> Bool {
        var cursor = position
        var covered = painted
        for direction in route {
            guard covered != level.openCells else { return false }
            let cells = MazeSolver.path(from: cursor, direction: direction, in: level.openCells)
            guard let destination = cells.last else { return false }
            covered.formUnion(cells)
            cursor = destination
        }
        guard covered == level.openCells, moves >= 0, moves <= Int.max - route.count else { return false }
        hintRoute = route
        hintIsOptimal = true
        lastProvenTotalMoves = moves + route.count
        return true
    }

    // Proof availability is ephemeral and is deliberately not trusted on decode.
    // Equality continues to describe persisted gameplay state.
    static func == (lhs: MazeRun, rhs: MazeRun) -> Bool {
        lhs.level == rhs.level && lhs.position == rhs.position && lhs.painted == rhs.painted
            && lhs.moves == rhs.moves && lhs.extraMovesGranted == rhs.extraMovesGranted
            && lhs.hintRoute == rhs.hintRoute && lhs.undoSteps == rhs.undoSteps
    }

    mutating func reset() { self = MazeRun(level: level) }
}
