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
              mask == SIMD4(entry.mask0, entry.mask1, entry.mask2, entry.mask3) else { return nil }
        return entry.minimumMoves
    }

    // Swift initializes this only on the first matching route request.
    private static let packedRoutes = Data(base64Encoded: encodedRoutes, options: .ignoreUnknownCharacters)
    private static let directions: [MoveDirection] = [.up, .down, .left, .right]

    /// Decode exactly the proved move count, then replay using the game rules
    /// before any directions or suffixes can enter the cache.
    static func optimalRoute(for level: MazeLevel) -> [MoveDirection]? {
        openingProof(for: level)?.route
    }

    static func openingProof(for level: MazeLevel) -> (route: [MoveDirection], states: [MazeRouteState])? {
        guard let minimum = minimumMoves(for: level), minimum <= routeStride * 4,
              let bytes = packedRoutes, bytes.count == routeStride * entries.count else { return nil }
        let offset = (level.number - 1) * routeStride
        let route = (0..<minimum).map { move in
            let byte = bytes[offset + move / 4]
            return directions[Int((byte >> (2 * (move % 4))) & 3)]
        }
        let entry = entries[level.number - 1]
        let complete = SIMD4(entry.mask0, entry.mask1, entry.mask2, entry.mask3)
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
