/// A slide graph operates on stopping points, rather than walking between tiles.
struct MazeSolver {
    // This tie order is part of numbered level identity. Keep it independent of
    // the declaration order of MoveDirection cases used by UI and input code.
    static let directionOrder = MoveDirection.allCases.sorted { $0.slot < $1.slot }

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
        var cursor = position
        while true {
            let (row, rowOverflow) = cursor.row.addingReportingOverflow(direction.rowDelta)
            let (column, columnOverflow) = cursor.column.addingReportingOverflow(direction.columnDelta)
            let cell = GridCell(row: row, column: column)
            guard !rowOverflow, !columnOverflow, enter(cell) else { break }
            cursor = cell
        }
        return cursor == position ? nil : cursor
    }

    /// Keep the mutually reachable stops whose slides cover the most tiles.
    static func playableRegion(in openCells: Set<GridCell>) -> (cells: Set<GridCell>, start: GridCell)? {
        guard let graph = MazeSlideGraph(openCells),
              let region = graph.region() else { return nil }
        return (MazeRouteState.cells(in: region.mask), GridCell(row: region.start / 16, column: region.start % 16))
    }

    /// Every reachable stop must return to start, and their slides must cover the board.
    static func isFullyPlayable(openCells: Set<GridCell>, start: GridCell) -> Bool {
        guard openCells.count > 1, openCells.contains(start),
              let graph = MazeSlideGraph(openCells) else { return false }
        return graph.region(from: start.maskIndex)?.mask == graph.open
    }

    /// A deterministic covering route; each BFS segment reaches at least one new tile.
    /// It is feasible, but it does not claim to be the globally shortest solution.
    static func coveringRoute(
        openCells: Set<GridCell>,
        position: GridCell,
        painted: Set<GridCell>
    ) -> [MoveDirection]? {
        guard openCells.contains(position), painted.isSubset(of: openCells) else { return nil }
        let covered = painted.union([position])
        if covered.count == openCells.count { return [] }
        if let graph = MazeSlideGraph(openCells), let initial = MazeRouteState(position: position, painted: covered) {
            return MazeRoutePlanner.greedyRoute(graph: graph, from: initial)
        }
        // Older saves can have coordinates outside the numbered 16×16 catalog.
        var painted = covered
        var cursor = position
        var solution: [MoveDirection] = []
        while painted.count < openCells.count {
            var queue: [(GridCell, [MoveDirection])] = [(cursor, [])]
            var visited: Set<GridCell> = [cursor]
            var index = 0
            search: while index < queue.count {
                let (cell, prefix) = queue[index]
                index += 1
                for slide in slides(from: cell, in: openCells) {
                    if slide.cells.contains(where: { !painted.contains($0) }) {
                        solution += prefix
                        solution.append(slide.direction)
                        painted.formUnion(slide.cells)
                        cursor = slide.destination
                        break search
                    }
                    if visited.insert(slide.destination).inserted {
                        queue.append((slide.destination, prefix + [slide.direction]))
                    }
                }
                if index == queue.count { return nil }
            }
        }
        return solution
    }

    /// Reject blocked swipes and directions after the last open cell is covered.
    static func covers(
        _ route: [MoveDirection], from position: GridCell, painted: Set<GridCell>, in open: Set<GridCell>,
        isCancelled: () -> Bool = { false }
    ) -> Bool {
        guard open.contains(position), painted.contains(position) else { return false }
        var cursor = position
        var covered = painted
        for (index, direction) in route.enumerated() {
            if index.isMultiple(of: 128), isCancelled() { return false }
            guard covered.count < open.count,
                  let stop = traverse(from: cursor, direction: direction, enter: { cell in
                      guard open.contains(cell) else { return false }
                      covered.insert(cell)
                      return true
                  }) else { return false }
            cursor = stop
        }
        return covered == open
    }
}

/// Compact replay snapshots double as exact cache keys for optimal suffixes.
struct MazeRouteState: Hashable, Sendable {
    private(set) var stop: Int
    private(set) var painted: SIMD4<UInt64>

    var position: GridCell { GridCell(row: stop / 16, column: stop % 16) }

    init(stop: Int, painted: SIMD4<UInt64>) {
        self.stop = stop
        self.painted = painted
    }

    init?(position: GridCell, painted: Set<GridCell>) {
        guard (0..<16).contains(position.row), (0..<16).contains(position.column),
              let mask = Self.mask(for: painted) else { return nil }
        self.init(stop: position.maskIndex, painted: mask)
    }

    static func mask(for cells: Set<GridCell>, width: Int = 16, height: Int = 16) -> SIMD4<UInt64>? {
        guard (1...16).contains(width), (1...16).contains(height) else { return nil }
        var words = SIMD4<UInt64>.zero
        for cell in cells {
            guard (0..<height).contains(cell.row), (0..<width).contains(cell.column) else { return nil }
            let index = cell.maskIndex
            words[index / 64] |= UInt64(1) << (index % 64)
        }
        return words
    }

    static func cellCount(in mask: SIMD4<UInt64>) -> Int {
        mask[0].nonzeroBitCount + mask[1].nonzeroBitCount + mask[2].nonzeroBitCount + mask[3].nonzeroBitCount
    }

    /// Iterate only set cells, in row-major or reverse row-major order.
    @inline(__always)
    static func forEachCell(in mask: SIMD4<UInt64>, reverse: Bool = false, _ visit: (Int) -> Void) {
        for index in 0..<4 {
            let lane = reverse ? 3 - index : index
            var bits = mask[lane]
            while bits != 0 {
                let bit = reverse ? 63 - bits.leadingZeroBitCount : bits.trailingZeroBitCount
                visit(lane * 64 + bit)
                bits &= ~(UInt64(1) << bit)
            }
        }
    }

    static func cells(in mask: SIMD4<UInt64>) -> Set<GridCell> {
        var cells = Set<GridCell>(minimumCapacity: cellCount(in: mask))
        forEachCell(in: mask) { cells.insert(GridCell(row: $0 / 16, column: $0 % 16)) }
        return cells
    }

    mutating func advance(_ direction: MoveDirection, in open: SIMD4<UInt64>) -> Bool {
        let destination = MazeSolver.traverse(from: position, direction: direction) { cell in
            guard (0..<16).contains(cell.row), (0..<16).contains(cell.column) else { return false }
            let index = cell.maskIndex
            let bit = UInt64(1) << (index % 64)
            guard open[index / 64] & bit != 0 else { return false }
            painted[index / 64] |= bit
            return true
        }
        guard let destination else { return false }
        stop = destination.maskIndex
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

    private let stops: SIMD4<UInt64>

    init?(_ cells: Set<GridCell>) {
        guard !cells.isEmpty, let open = MazeRouteState.mask(for: cells) else { return nil }
        self.init(open: open)
    }

    init(open: SIMD4<UInt64>) {
        self.open = open
        // A lane holds four 16-bit rows. Carry the last/first row across
        // lanes vertically and mask out row boundaries horizontally.
        let up = open & ((open &<< 16) | (SIMD4(0, open[0], open[1], open[2]) &>> 48))
        let down = open & ((open &>> 16) | (SIMD4(open[1], open[2], open[3], 0) &<< 48))
        let left = open & (open &<< 1) & SIMD4(repeating: 0xfffe_fffe_fffe_fffe)
        let right = open & (open &>> 1) & SIMD4(repeating: 0x7fff_7fff_7fff_7fff)
        let endpoints = (up ^ down) | (left ^ right)
        self.stops = endpoints == .zero ? open : endpoints

        // A slide paints its neighbor and then the same path as a slide
        // from that neighbor. Sweep toward increasing indices for up/left
        // and decreasing indices for down/right so that path is ready.
        var edges = [Edge?](repeating: nil, count: 256 * 4)
        @inline(__always)
        func sweep(_ sources: SIMD4<UInt64>, slot: Int, step: Int) {
            MazeRouteState.forEachCell(in: sources, reverse: step > 0) { cell in
                let next = cell + step
                let path = edges[next * 4 + slot]
                var mask = path?.mask ?? .zero
                mask[next / 64] |= UInt64(1) << (next % 64)
                edges[cell * 4 + slot] = Edge(destination: path?.destination ?? next, mask: mask)
            }
        }
        // Slots follow MazeSolver.directionOrder.
        sweep(up, slot: 0, step: -16)
        sweep(down, slot: 1, step: 16)
        sweep(left, slot: 2, step: -1)
        sweep(right, slot: 3, step: 1)
        self.edges = edges
    }

    /// Tarjan's algorithm. An edge to an active stop stays in the same SCC,
    /// including a DFS child whose component has not closed on return.
    func region(from start: Int? = nil) -> (mask: SIMD4<UInt64>, start: Int)? {
        guard open != .zero else { return nil }
        var discovery = [Int](repeating: -1, count: 256)
        var stack: [Int] = []
        stack.reserveCapacity(256)
        var counter = 0
        var best = SIMD4<UInt64>.zero
        var bestCount = 0
        var bestStart = 0
        var components = 0

        @discardableResult
        func visit(_ node: Int) -> (low: Int, mask: SIMD4<UInt64>, first: Int) {
            let index = counter
            discovery[node] = index
            counter += 1
            let bottom = stack.count
            stack.append(node)
            var low = index
            var covered = SIMD4<UInt64>.zero
            var first = node
            for slot in 0..<4 {
                guard let edge = edges[node * 4 + slot] else { continue }
                let next = edge.destination
                if discovery[next] == -1 {
                    let child = visit(next)
                    if discovery[next] == .max { continue }
                    low = min(low, child.low)
                    covered |= child.mask
                    first = min(first, child.first)
                } else {
                    if discovery[next] == .max { continue }
                    low = min(low, discovery[next])
                }
                covered |= edge.mask
            }
            if low == index {
                components += 1
                // Every stop in a nontrivial component is painted by an incoming
                // slide. Include the root explicitly for singleton components.
                covered[node / 64] |= UInt64(1) << (node % 64)
                while stack.count > bottom { discovery[stack.removeLast()] = .max }
                let count = MazeRouteState.cellCount(in: covered)
                // Favor the last tie to preserve numbered levels and starts.
                if count >= bestCount {
                    bestCount = count
                    bestStart = first
                    best = covered
                }
            }
            return (low, covered, first)
        }

        if let start {
            visit(start)
            guard components == 1 else { return nil }
        } else {
            // Non-stops cannot join any nontrivial SCC. A slide from a
            // corridor interior ends at an endpoint reachable from the
            // earlier (top or left) endpoint, so skipping these roots leaves
            // the DFS tie order intact. If all cells are isolated, use all.
            MazeRouteState.forEachCell(in: stops) { node in
                if discovery[node] == -1 { visit(node) }
            }
        }
        return (best, bestStart)
    }
}
