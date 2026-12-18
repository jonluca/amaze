/// Structural constraints independent of a particular greedy covering route.
struct MazeTopology: Equatable, Sendable {
    let decisionStops: Int
    let deadEnds: Int
    let stoppingCells: Int
    let minimumSegments: Int
    let minimumRevisitedSteps: Int

    init(openCells: Set<GridCell>, start: GridCell) {
        self.init(graph: openCells.contains(start) ? MazeSlideGraph(openCells) : nil, start: start)
    }

    init(graph: MazeSlideGraph?, start: GridCell) {
        guard let graph else {
            decisionStops = 0
            deadEnds = 0
            stoppingCells = 0
            minimumSegments = 0
            minimumRevisitedSteps = 0
            return
        }
        let origin = start.row * 16 + start.column
        var seen = [Bool](repeating: false, count: 256)
        seen[origin] = true
        var stops = [origin]
        var decisions = 0
        var leaves = 0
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
            if degree >= 3 { decisions += 1 }
            guard degree == 1 else { continue }
            leaves += 1
            guard cell != origin, let end = graph.edges[cell * 4 + direction]?.destination else { continue }

            let move = MazeSolver.directionOrder[direction]
            let step = move.rowDelta * 16 + move.columnDelta
            var cursor = cell
            var distance = 0
            while cursor != end {
                cursor += step
                distance += 1
                if cursor == origin { break }
                var neighbors = 0
                for slot in 0..<4 where graph.edges[cursor * 4 + slot] != nil { neighbors += 1 }
                if neighbors != 2 { break }
            }
            returns += distance
            longest = max(longest, distance)
        }
        decisionStops = decisions
        deadEnds = leaves
        stoppingCells = stops.count
        minimumSegments = Self.segmentCoverLowerBound(graph: graph, start: origin)
        // A walk must leave every visited leaf except its final stop.
        minimumRevisitedSteps = returns - longest
    }

    /// Each swipe lies within one maximal horizontal or vertical segment.
    /// By König's theorem, maximum matching gives the minimum segment cover.
    private static func segmentCoverLowerBound(graph: MazeSlideGraph, start: Int) -> Int {
        // All cells of a horizontal segment form a contiguous range. A
        // cell's upward slide identifies its vertical segment, even when
        // blocked. Exclude the painted start without splitting the range.
        let up = MazeSolver.directionOrder.firstIndex(of: .up)!
        let right = MazeSolver.directionOrder.firstIndex(of: .right)!
        var matches = [Int](repeating: -1, count: 256)
        // Stamp each augmenting-path search with its unique starting segment.
        var visited = [Int](repeating: -1, count: 256)
        func augment(_ segment: Int, attempt: Int) -> Bool {
            let end = graph.edges[segment * 4 + right]?.destination ?? segment
            for cell in segment...end where cell != start {
                let other = graph.edges[cell * 4 + up]?.destination ?? cell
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
        for lane in 0..<4 {
            let cells = graph.open[lane]
            // Each row occupies 16 bits. Omit cells with an open left neighbor.
            var starts = cells & ~((cells << 1) & 0xfffe_fffe_fffe_fffe)
            while starts != 0 {
                let segment = lane * 64 + starts.trailingZeroBitCount
                if augment(segment, attempt: segment) { count += 1 }
                starts &= starts - 1
            }
        }
        return count
    }
}
