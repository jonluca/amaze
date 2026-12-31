/// Structural constraints independent of a particular greedy covering route.
struct MazeTopology: Equatable, Sendable {
    private(set) var decisionStops = 0
    private(set) var deadEnds = 0
    private(set) var stoppingCells = 0
    private(set) var minimumSegments = 0
    private(set) var minimumRevisitedSteps = 0

    init(openCells: Set<GridCell>, start: GridCell) {
        self.init(graph: openCells.contains(start) ? MazeSlideGraph(openCells) : nil, start: start)
    }

    init(graph: MazeSlideGraph?, start: GridCell) {
        guard let graph else { return }
        let origin = start.maskIndex
        var seen = [Bool](repeating: false, count: 256)
        seen[origin] = true
        var stops = [origin]
        var returns = 0
        var longest = 0
        var head = 0
        while head < stops.count {
            let cell = stops[head]
            head += 1
            let exits = graph.edges[(cell * 4)..<(cell * 4 + 4)]
            var degree = 0
            var direction = 0
            for (slot, exit) in exits.enumerated() {
                guard let next = exit?.destination else { continue }
                degree += 1
                direction = slot
                if !seen[next] {
                    seen[next] = true
                    stops.append(next)
                }
            }
            if degree >= 3 { decisionStops += 1 }
            guard degree == 1 else { continue }
            deadEnds += 1
            guard cell != origin, let end = graph.edges[cell * 4 + direction]?.destination else { continue }

            let distance = Self.returnDistance(in: graph, from: cell, to: end, start: origin, slot: direction)
            returns += distance
            longest = max(longest, distance)
        }
        stoppingCells = stops.count
        minimumSegments = Self.segmentCoverLowerBound(graph: graph, start: origin)
        // A walk must leave every visited leaf except its final stop.
        minimumRevisitedSteps = returns - longest
    }

    /// The corridor out of a dead end must be retraced up to its first junction or the start.
    private static func returnDistance(in graph: MazeSlideGraph, from cell: Int, to end: Int, start: Int, slot: Int) -> Int {
        let move = MazeSolver.directionOrder[slot]
        let step = move.rowDelta * 16 + move.columnDelta
        var cursor = cell
        var distance = 0
        while cursor != end {
            cursor += step
            distance += 1
            if cursor == start { break }
            var neighbors = 0
            for slot in 0..<4 where graph.edges[cursor * 4 + slot] != nil { neighbors += 1 }
            if neighbors != 2 { break }
        }
        return distance
    }

    /// Each swipe lies within one maximal horizontal or vertical segment.
    /// By König's theorem, maximum matching gives the minimum segment cover.
    private static func segmentCoverLowerBound(graph: MazeSlideGraph, start: Int) -> Int {
        // All cells of a horizontal segment form a contiguous range. A
        // cell's upward slide identifies its vertical segment, even when
        // blocked. Exclude the painted start without splitting the range.
        var matches = [Int](repeating: -1, count: 256)
        // Stamp each augmenting-path search with its unique starting segment.
        var visited = [Int](repeating: -1, count: 256)
        func augment(_ segment: Int, attempt: Int) -> Bool {
            let end = graph.edges[segment * 4 + MoveDirection.right.slot]?.destination ?? segment
            for cell in segment...end where cell != start {
                let other = graph.edges[cell * 4 + MoveDirection.up.slot]?.destination ?? cell
                guard visited[other] != attempt else { continue }
                visited[other] = attempt
                let previous = matches[other]
                if previous == -1 || augment(previous, attempt: attempt) {
                    matches[other] = segment
                    return true
                }
            }
            return false
        }
        var count = 0
        // A horizontal segment starts at each cell without a left neighbor.
        let left = (graph.open &<< 1) & SIMD4(repeating: 0xfffe_fffe_fffe_fffe)
        MazeRouteState.forEachCell(in: graph.open & ~left) { segment in
            if augment(segment, attempt: segment) { count += 1 }
        }
        return count
    }
}
