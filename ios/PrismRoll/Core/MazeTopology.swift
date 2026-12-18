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
        // Identify each segment by its leftmost or topmost stop, already
        // available as the slide endpoint. A blocked swipe stays at the cell.
        let left = MazeSolver.directionOrder.firstIndex(of: .left)!
        let up = MazeSolver.directionOrder.firstIndex(of: .up)!
        var edges = [[Int]](repeating: [], count: 256)
        for cell in 0..<256 where cell != start {
            guard graph.open[cell / 64] & (UInt64(1) << (cell % 64)) != 0 else { continue }
            let horizontal = graph.edges[cell * 4 + left]?.destination ?? cell
            let vertical = graph.edges[cell * 4 + up]?.destination ?? cell
            edges[horizontal].append(vertical)
        }
        var matches = [Int](repeating: -1, count: 256)
        // Stamp each augmenting-path search with its unique starting segment.
        var visited = [Int](repeating: -1, count: 256)
        func augment(_ segment: Int, attempt: Int) -> Bool {
            for other in edges[segment] where visited[other] != attempt {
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
        for segment in edges.indices where !edges[segment].isEmpty {
            if augment(segment, attempt: segment) { count += 1 }
        }
        return count
    }
}
