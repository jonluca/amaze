struct MazeRun: Codable, Equatable, Sendable {
    let level: MazeLevel
    private(set) var position: GridCell
    private(set) var painted: Set<GridCell>
    private(set) var moves: Int
    private(set) var extraMovesGranted: Int
    private var hint: Hint
    private var undoSteps: [UndoStep] = []

    /// A deviation can only increase the shortest achievable total. Keep the
    /// previous lower bound during re-planning, but never trust it after decoding.
    private enum Hint: Encodable, Equatable, Sendable {
        case optimal(ArraySlice<MoveDirection>)
        case fallback(ArraySlice<MoveDirection>, lowerBound: Int? = nil)

        var route: ArraySlice<MoveDirection> {
            switch self {
            case .optimal(let route), .fallback(let route, _): route
            }
        }

        func encode(to encoder: Encoder) throws { try Array(route).encode(to: encoder) }
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.route == rhs.route }
    }

    var hintIsOptimal: Bool {
        if case .optimal = hint { return true }
        return false
    }

    var lastProvenTotalMoves: Int? {
        switch hint {
        case .optimal(let route): moves + route.count
        case .fallback(_, let lowerBound): lowerBound
        }
    }

    /// Only the tiles first painted by this swipe need to be cleared. Keep
    /// hints in memory for instant feedback, but never trust a saved proof.
    private struct UndoStep: Codable, Equatable, Sendable {
        let start: GridCell
        let newPaint: [GridCell]
        var hint: Hint = .fallback([])

        private enum CodingKeys: String, CodingKey { case start, newPaint }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.start == rhs.start && lhs.newPaint == rhs.newPaint
        }
    }

    private enum CodingKeys: String, CodingKey {
        case level, position, painted, moves, extraMovesGranted, undoSteps
        case hint = "hintRoute"
    }

    init(level: MazeLevel) {
        self.level = level
        position = level.start
        painted = [level.start]
        moves = 0
        extraMovesGranted = 0
        hint = .fallback(level.solution[...])
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        level = try values.decode(MazeLevel.self, forKey: .level)
        position = try values.decode(GridCell.self, forKey: .position)
        painted = try values.decode(Set<GridCell>.self, forKey: .painted)
        moves = max(0, try values.decode(Int.self, forKey: .moves))
        extraMovesGranted = max(0, try values.decodeIfPresent(Int.self, forKey: .extraMovesGranted) ?? 0)
        undoSteps = try values.decodeIfPresent([UndoStep].self, forKey: .undoSteps) ?? []
        if let route = try? values.decode([MoveDirection].self, forKey: .hint),
           route.isEmpty || MazeSolver.covers(route, from: position, painted: painted, in: level.openCells) {
            hint = .fallback(route[...])
        } else {
            let fallback = MazeSolver.coveringRoute(openCells: level.openCells, position: position, painted: painted)
            hint = .fallback((fallback ?? [])[...])
        }
    }

    var isComplete: Bool { painted == level.openCells }
    var isFailed: Bool { !isComplete && remainingMoves == 0 }
    var effectiveMoveLimit: Int? {
        level.moveLimit.map { base in
            let sum = base.addingReportingOverflow(extraMovesGranted)
            return sum.overflow ? Int.max : sum.partialValue
        }
    }
    var remainingMoves: Int? { effectiveMoveLimit.map { $0 > moves ? $0 - moves : 0 } }
    var collectedCoinCells: Set<GridCell> { painted.intersection(level.coinCells) }
    var hintDirection: MoveDirection? { isComplete || isFailed ? nil : hint.route.first }

    /// A false value means useful guidance remains, but the challenge budget may not suffice.
    var hintIsGuaranteed: Bool {
        hintDirection != nil && (remainingMoves.map { hint.route.count <= $0 } ?? true)
    }

    /// The app owns ad eligibility. A rewarded allowance can revive a failed move challenge.
    @discardableResult
    mutating func grantExtraMoves(count: Int) -> Bool {
        guard count > 0, !isComplete, let limit = effectiveMoveLimit, limit >= 0 else { return false }
        let granted = min(count, Int.max - limit, Int.max - extraMovesGranted)
        guard granted > 0 else { return false }
        extraMovesGranted += granted
        return true
    }

    @discardableResult
    mutating func move(_ direction: MoveDirection, recomputeFallbackHint: Bool = true,
                       recordUndo: Bool = false) -> [GridCell] {
        guard !isComplete, !isFailed, moves < Int.max else { return [] }
        let cells = MazeSolver.path(from: position, direction: direction, in: level.openCells)
        guard let destination = cells.last else { return [] }
        if recordUndo {
            undoSteps.append(UndoStep(start: position, newPaint: cells.filter { !painted.contains($0) },
                                      hint: hint))
        } else if !undoSteps.isEmpty {
            undoSteps.removeAll()
        }
        position = destination
        painted.formUnion(cells)
        if hint.route.first == direction {
            let suffix: ArraySlice<MoveDirection> = isComplete ? [] : hint.route.dropFirst()
            hint = hintIsOptimal ? .optimal(suffix) : .fallback(suffix, lowerBound: lastProvenTotalMoves)
        } else {
            let fallback = recomputeFallbackHint && !isComplete ? MazeSolver.coveringRoute(
                openCells: level.openCells, position: position, painted: painted
            ) : nil
            hint = .fallback((fallback ?? [])[...], lowerBound: lastProvenTotalMoves)
        }
        moves += 1
        if isComplete { undoSteps.removeAll() }
        return cells
    }

    var canUndo: Bool { moves > 0 && !undoSteps.isEmpty && !isComplete }

    @discardableResult
    mutating func undo() -> Bool {
        guard canUndo, let step = undoSteps.popLast() else { return false }
        position = step.start
        painted.subtract(step.newPaint)
        moves -= 1
        hint = step.hint
        return true
    }

    /// Install only routes returned by a proved optimizer result. Legality is
    /// checked here; proving minimality remains the native solver's responsibility.
    @discardableResult
    mutating func installOptimalRoute(_ route: [MoveDirection]) -> Bool {
        guard moves <= Int.max - route.count,
              MazeSolver.covers(route, from: position, painted: painted, in: level.openCells) else { return false }
        hint = .optimal(route[...])
        return true
    }

    mutating func reset() { self = MazeRun(level: level) }
}
