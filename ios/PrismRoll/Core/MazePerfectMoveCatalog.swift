import Foundation

/// Offline native proofs for the first 1,000 Classic boards. Both counts and
/// routes require exact geometry, so level changes fall back to a fresh proof.
enum MazePerfectMoveCatalog {
    struct Entry: Sendable {
        let width: Int
        let height: Int
        let startIndex: Int
        let mask0: UInt64
        let mask1: UInt64
        let mask2: UInt64
        let mask3: UInt64
        let minimumMoves: Int

        var open: SIMD4<UInt64> { SIMD4(mask0, mask1, mask2, mask3) }
    }

    /// Cheap in-memory lookup; no level generation, file access, or native work.
    static func minimumMoves(for level: MazeLevel) -> Int? {
        guard level.mode == .endless, level.number > 0, level.number <= entries.count else { return nil }
        let entry = entries[level.number - 1]
        guard level.width == entry.width, level.height == entry.height,
              (0..<level.height).contains(level.start.row),
              (0..<level.width).contains(level.start.column),
              level.start.row * 16 + level.start.column == entry.startIndex else { return nil }

        guard let mask = MazeRouteState.mask(for: level.openCells, width: level.width, height: level.height),
              mask == entry.open else { return nil }
        return entry.minimumMoves
    }

    // Load the two tables independently. Opening a board needs only its
    // original seeded solution, which need not be a shortest route.
    private static let packedSolutions = Data(base64Encoded: encodedSolutions, options: .ignoreUnknownCharacters)
    private static let packedRoutes = Data(base64Encoded: encodedRoutes, options: .ignoreUnknownCharacters)
    private static let directions: [MoveDirection] = [.up, .down, .left, .right]

    private static func decode(_ bytes: Data, offset: Int, count: Int) -> [MoveDirection] {
        (0..<count).map { move in
            let byte = bytes[offset + move / 4]
            return directions[Int((byte >> (2 * (move % 4))) & 3)]
        }
    }

    /// The offline generator checks this table against the seeded search.
    /// Fall back to that search if a bundled solution cannot be replayed.
    static func classicBoard(number: Int) -> (size: Int, cells: Set<GridCell>, start: GridCell, route: [MoveDirection])? {
        guard number > 0, number <= entries.count, let bytes = packedSolutions,
              bytes.count == solutionStride * entries.count else { return nil }
        let entry = entries[number - 1]
        let size = MazeDifficulty(number: number, mode: .endless).size
        let offset = (number - 1) * solutionStride
        let count = Int(bytes[offset])
        guard entry.width == size, entry.height == size, count >= entry.minimumMoves,
              count <= (solutionStride - 1) * 4 else { return nil }
        let start = GridCell(row: entry.startIndex / 16, column: entry.startIndex % 16)
        let cells = MazeRouteState.cells(in: entry.open)
        guard cells.contains(start), size == 16 || cells.allSatisfy({ $0.row < size && $0.column < size }),
              var state = MazeRouteState(position: start, painted: [start]) else { return nil }
        let route = decode(bytes, offset: offset + 1, count: count)
        for direction in route {
            guard state.painted != entry.open, state.advance(direction, in: entry.open) else { return nil }
        }
        guard state.painted == entry.open else { return nil }
        return (size, cells, start, route)
    }

    /// Decode exactly the proved move count, then replay using the game rules
    /// before any directions or suffixes can enter the cache.
    static func optimalRoute(for level: MazeLevel) -> [MoveDirection]? {
        openingProof(for: level)?.route
    }

    static func openingProof(for level: MazeLevel) -> (route: [MoveDirection], states: [MazeRouteState])? {
        guard let minimum = minimumMoves(for: level), minimum <= routeStride * 4,
              let bytes = packedRoutes, bytes.count == routeStride * entries.count else { return nil }
        let offset = (level.number - 1) * routeStride
        let route = decode(bytes, offset: offset, count: minimum)
        let complete = entries[level.number - 1].open
        guard var state = MazeRouteState(position: level.start, painted: [level.start]) else { return nil }
        var states = [state]
        states.reserveCapacity(route.count + 1)
        for direction in route {
            guard state.painted != complete, state.advance(direction, in: complete) else { return nil }
            states.append(state)
        }
        guard state.painted == complete else { return nil }
        return (route, states)
    }
}
