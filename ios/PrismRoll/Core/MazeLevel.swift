struct MazeLevel: Codable, Equatable, Sendable {
    let number: Int
    let mode: GameMode
    let width: Int
    let height: Int
    let openCells: Set<GridCell>
    let start: GridCell
    let solution: [MoveDirection]
    let moveLimit: Int?
    let timeLimit: Double?
    let coinCells: Set<GridCell>

    static let coinValue = 5
    static let maximumCoinCount = 3

    private enum CodingKeys: String, CodingKey {
        case number, mode, width, height, openCells, start, solution, moveLimit, timeLimit, coinCells
    }

    init(
        number: Int, mode: GameMode, width: Int, height: Int,
        openCells: Set<GridCell>, start: GridCell, solution: [MoveDirection],
        moveLimit: Int?, timeLimit: Double? = nil, coinCells: Set<GridCell> = []
    ) {
        self.number = number
        self.mode = mode
        self.width = width
        self.height = height
        self.openCells = openCells
        self.start = start
        self.solution = solution
        self.moveLimit = moveLimit
        self.timeLimit = timeLimit
        self.coinCells = coinCells
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = try values.decode(Int.self, forKey: .number)
        mode = try values.decode(GameMode.self, forKey: .mode)
        width = try values.decode(Int.self, forKey: .width)
        height = try values.decode(Int.self, forKey: .height)
        openCells = try values.decode(Set<GridCell>.self, forKey: .openCells)
        start = try values.decode(GridCell.self, forKey: .start)
        solution = try values.decode([MoveDirection].self, forKey: .solution)
        moveLimit = try values.decodeIfPresent(Int.self, forKey: .moveLimit)
        timeLimit = try values.decodeIfPresent(Double.self, forKey: .timeLimit)
        coinCells = try values.decodeIfPresent(Set<GridCell>.self, forKey: .coinCells) ?? []
    }

    /// Numbered boards are deterministic for every player.
    static func generate(number: Int, mode: GameMode) -> MazeLevel {
        generate(number: number, mode: mode, difficultyNumber: number)
    }

    /// Route and reward metadata can evolve without invalidating painted tiles.
    func hasSameGrid(as other: MazeLevel) -> Bool {
        width == other.width && height == other.height
            && start == other.start && openCells == other.openCells
    }

    /// Separate the seeded identity from progression for multi-maze courses.
    static func generate(number: Int, mode: GameMode, difficultyNumber: Int) -> MazeLevel {
        let classic = mode == .endless && number == difficultyNumber
        if classic, let board = MazePerfectMoveCatalog.classicBoard(number: number) {
            return classicLevel(number: number, size: board.size, cells: board.cells,
                                start: board.start, route: board.route)
        }
        let variation = classic ? MazeClassicBoardSeeds.variation(for: number) : 0
        return generateProcedural(number: number, mode: mode,
                                  difficultyNumber: difficultyNumber, variation: variation)
    }

    /// Build one candidate using its level number and a deterministic seed
    /// variation. The offline catalog chooses variations before runtime.
    static func generateProcedural(
        number: Int, mode: GameMode, difficultyNumber: Int, variation: UInt64 = 0
    ) -> MazeLevel {
        let number = max(1, number)
        let difficultyNumber = max(1, difficultyNumber)
        let difficulty = MazeDifficulty(number: difficultyNumber, mode: mode)
        let size = difficulty.size
        let salt: UInt64 = switch mode {
        case .endless: 0x505249534D524F4C
        case .challenge: 0x4348414C4C454E47
        case .timed: 0x54494D4552555348
        }
        let seed = UInt64(number) &* 0x9E3779B97F4A7C15 ^ salt ^ (variation &* 0xD1B54A32D192ED03)
        let board = MazeLayout.generate(difficulty: difficulty, seed: seed)
        if mode == .endless {
            return classicLevel(number: number, size: size, cells: board.cells, start: board.start, route: board.route)
        }
        let allowance = difficultyNumber <= 5 ? 3 : difficultyNumber <= 20 ? 2 : 1
        let moveLimit = mode == .challenge ? board.route.count + allowance : nil
        let timeLimit = mode == .timed ? Double(max(30, board.route.count * 2 + 15)) : nil
        return MazeLevel(number: number, mode: mode, width: size, height: size,
                         openCells: board.cells, start: board.start, solution: board.route,
                         moveLimit: moveLimit, timeLimit: timeLimit)
    }

    private static func classicLevel(number: Int, size: Int, cells: Set<GridCell>,
                                     start: GridCell, route: [MoveDirection]) -> MazeLevel {
        var coinCells: Set<GridCell> = []
        if number.isMultiple(of: 5) {
            // Use a separate generator so adding collectibles cannot change the maze.
            var coinRandom = SeededGenerator(seed: UInt64(number) ^ 0x434F494E424F4E55)
            var available = cells.subtracting([start]).sorted()
            for _ in 0..<min(maximumCoinCount, available.count) {
                coinCells.insert(available.remove(at: coinRandom.integer(lessThan: available.count)))
            }
        }
        return MazeLevel(number: number, mode: .endless, width: size, height: size,
                         openCells: cells, start: start, solution: route, moveLimit: nil, coinCells: coinCells)
    }
}
