/// A slide graph operates on stopping points, rather than walking between tiles.
struct MazeSolver {
    // This tie order is part of numbered level identity. Keep it independent of
    // the declaration order of MoveDirection cases used by UI and input code.
    static let directionOrder: [MoveDirection] = [.up, .down, .left, .right]

    static func slides(from position: GridCell, in openCells: Set<GridCell>) -> [MazeSlide] {
        directionOrder.compactMap { direction in
            let cells = path(from: position, direction: direction, in: openCells)
            return cells.isEmpty ? nil : MazeSlide(direction: direction, cells: cells)
        }
    }

    static func path(
        from position: GridCell,
        direction: MoveDirection,
        in openCells: Set<GridCell>
    ) -> [GridCell] {
        var cells: [GridCell] = []
        traverse(from: position, direction: direction) { cell in
            guard openCells.contains(cell) else { return false }
            cells.append(cell)
            return true
        }
        return cells
    }

    /// Visit each open cell until the first wall, without allocating a path
    /// when the caller only needs the painted mask and final stop.
    @discardableResult
    static func traverse(
        from position: GridCell, direction: MoveDirection, enter: (GridCell) -> Bool
    ) -> GridCell? {
        var cursor = position.neighbor(in: direction)
        var destination: GridCell?
        while enter(cursor) {
            destination = cursor
            cursor = cursor.neighbor(in: direction)
        }
        return destination
    }

    /// Keep the mutually reachable stops whose slides cover the most tiles.
    static func playableRegion(in openCells: Set<GridCell>) -> (cells: Set<GridCell>, start: GridCell)? {
        guard let graph = MazeSlideGraph(openCells),
              let region = graph.region() else { return nil }
        let cells = openCells.filter { cell in
            let id = cell.row * 16 + cell.column
            return region.mask[id / 64] & (UInt64(1) << (id % 64)) != 0
        }
        return (cells, GridCell(row: region.start / 16, column: region.start % 16))
    }

    /// Every reachable stop must return to start, and their slides must cover the board.
    static func isFullyPlayable(openCells: Set<GridCell>, start: GridCell) -> Bool {
        guard openCells.count > 1, openCells.contains(start),
              let graph = MazeSlideGraph(openCells) else { return false }
        return graph.region(from: start.row * 16 + start.column)?.mask == graph.open
    }

    /// A deterministic covering route; each BFS segment reaches at least one new tile.
    /// It is feasible, but it does not claim to be the globally shortest solution.
    static func coveringRoute(
        openCells: Set<GridCell>,
        position: GridCell,
        painted: Set<GridCell>
    ) -> [MoveDirection]? {
        guard openCells.contains(position), painted.isSubset(of: openCells) else { return nil }
        var cursor = position
        var covered = painted.union([position])
        var solution: [MoveDirection] = []
        var cache: [GridCell: [MazeSlide]] = [:]
        while covered.count < openCells.count {
            var queue: [(cell: GridCell, route: [MoveDirection])] = [(cursor, [])]
            var visited: Set<GridCell> = [cursor]
            var index = 0
            var found: [MoveDirection]?
            while index < queue.count && found == nil {
                let item = queue[index]
                index += 1
                let moves = cache[item.cell] ?? slides(from: item.cell, in: openCells)
                cache[item.cell] = moves
                for slide in moves {
                    let route = item.route + [slide.direction]
                    if slide.cells.contains(where: { !covered.contains($0) }) {
                        found = route
                        break
                    }
                    if visited.insert(slide.destination).inserted {
                        queue.append((slide.destination, route))
                    }
                }
            }
            guard let route = found else { return nil }
            for direction in route {
                let cells = path(from: cursor, direction: direction, in: openCells)
                guard let destination = cells.last else { return nil }
                covered.formUnion(cells)
                cursor = destination
            }
            solution.append(contentsOf: route)
        }
        return solution
    }
}

/// Compact replay snapshots double as exact cache keys for optimal suffixes.
struct MazeRouteState: Hashable, Sendable {
    private(set) var position: GridCell
    private(set) var painted: SIMD4<UInt64>

    init?(position: GridCell, painted: Set<GridCell>) {
        guard let mask = Self.mask(for: painted) else { return nil }
        self.position = position
        self.painted = mask
    }

    static func mask(for cells: Set<GridCell>, width: Int = 16, height: Int = 16) -> SIMD4<UInt64>? {
        guard (1...16).contains(width), (1...16).contains(height) else { return nil }
        var words: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
        for cell in cells {
            guard (0..<height).contains(cell.row), (0..<width).contains(cell.column) else { return nil }
            let index = cell.row * 16 + cell.column
            let bit = UInt64(1) << (index % 64)
            switch index / 64 {
            case 0: words.0 |= bit
            case 1: words.1 |= bit
            case 2: words.2 |= bit
            case 3: words.3 |= bit
            default: return nil
            }
        }
        return SIMD4(words.0, words.1, words.2, words.3)
    }

    mutating func advance(_ direction: MoveDirection, in open: SIMD4<UInt64>) -> Bool {
        let destination = MazeSolver.traverse(from: position, direction: direction) { cell in
            guard (0..<16).contains(cell.row), (0..<16).contains(cell.column) else { return false }
            let index = cell.row * 16 + cell.column
            let bit = UInt64(1) << (index % 64)
            guard open[index / 64] & bit != 0 else { return false }
            painted[index / 64] |= bit
            return true
        }
        guard let destination else { return false }
        position = destination
        return true
    }
}

/// Numbered levels use at most 16×16 cells. Each swipe stores just its stop
/// and paint mask, shared by the playability check and greedy route planner.
struct MazeSlideGraph {
    struct Edge {
        let destination: Int
        let mask: SIMD4<UInt64>
    }

    let open: SIMD4<UInt64>
    let edges: [Edge?]

    init?(_ cells: Set<GridCell>) {
        guard !cells.isEmpty, let open = MazeRouteState.mask(for: cells) else { return nil }
        self.open = open
        var edges = [Edge?](repeating: nil, count: 256 * 4)
        for cell in cells {
            let source = cell.row * 16 + cell.column
            guard let blank = MazeRouteState(position: cell, painted: []) else { return nil }
            for (index, direction) in MazeSolver.directionOrder.enumerated() {
                var next = blank
                guard next.advance(direction, in: open) else { continue }
                let destination = next.position.row * 16 + next.position.column
                edges[source * 4 + index] = Edge(destination: destination, mask: next.painted)
            }
        }
        self.edges = edges
    }

    /// Tarjan's algorithm finds strongly connected components in one traversal.
    /// When a start is supplied, every reachable stop must belong to its component.
    func region(from start: Int? = nil) -> (mask: SIMD4<UInt64>, start: Int)? {
        var discovery = [Int](repeating: -1, count: 256)
        var component = [Int](repeating: -1, count: 256)
        var stack: [Int] = []
        var counter = 0
        var best = SIMD4<UInt64>.zero
        var bestCount = 0
        var bestStart = 0
        var components = 0

        @discardableResult
        func visit(_ node: Int) -> Int {
            let index = counter
            discovery[node] = index
            counter += 1
            let bottom = stack.count
            stack.append(node)
            var low = index
            for slot in 0..<4 {
                guard let next = edges[node * 4 + slot]?.destination else { continue }
                if discovery[next] == -1 {
                    low = min(low, visit(next))
                } else if component[next] == -1 {
                    low = min(low, discovery[next])
                }
            }
            guard low == index else { return low }
            components += 1
            for stop in stack[bottom...] { component[stop] = node }
            var covered = SIMD4<UInt64>.zero
            var first = node
            for stop in stack[bottom...] {
                first = min(first, stop)
                covered[stop / 64] |= UInt64(1) << (stop % 64)
                for slot in 0..<4 {
                    if let edge = edges[stop * 4 + slot], component[edge.destination] == node {
                        covered |= edge.mask
                    }
                }
            }
            stack.removeLast(stack.count - bottom)
            let count = covered[0].nonzeroBitCount + covered[1].nonzeroBitCount
                + covered[2].nonzeroBitCount + covered[3].nonzeroBitCount
            // Components finish in the opposite order to the old reverse DFS.
            // Favor the last tie to keep every numbered board and start stable.
            if count >= bestCount {
                bestCount = count
                bestStart = first
                best = covered
            }
            return low
        }

        if let start {
            visit(start)
            guard components == 1 else { return nil }
        } else {
            for node in 0..<256 where discovery[node] == -1 {
                if open[node / 64] & (UInt64(1) << (node % 64)) != 0 { visit(node) }
            }
        }
        return (best, bestStart)
    }
}
