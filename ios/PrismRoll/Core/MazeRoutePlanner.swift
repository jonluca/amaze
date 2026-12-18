/// Generation-only route improvement. The live hint solver retains its stable tie order.
struct MazeRoutePlanner {
    private struct SearchState: Hashable {
        let stop: Int
        let painted: UInt64
    }

    private struct SearchNode {
        let state: SearchState
        let parent: Int
        let direction: MoveDirection?
    }

    static func route(openCells: Set<GridCell>, start: GridCell, exactStateLimit: Int = 0,
                      preparedGraph: MazeSlideGraph? = nil) -> [MoveDirection]? {
        if exactStateLimit > 0, openCells.count < 64 {
            var graph: [GridCell: [MazeSlide]] = [:]
            var pending = [start]
            while let cell = pending.popLast() {
                guard graph[cell] == nil else { continue }
                let slides = MazeSolver.slides(from: cell, in: openCells)
                graph[cell] = slides
                pending.append(contentsOf: slides.map(\.destination))
            }
            if let exact = shortestRoute(openCells: openCells, start: start, graph: graph, limit: exactStateLimit) {
                return exact
            }
        }

        guard openCells.contains(start), let graph = preparedGraph ?? MazeSlideGraph(openCells),
              let initial = MazeRouteState(position: start, painted: [start]) else { return nil }
        let origin = start.row * 16 + start.column
        let directions = MazeSolver.directionOrder
        var best: [MoveDirection]?
        var queue = [Int]()
        queue.reserveCapacity(openCells.count)
        var parent = [Int](repeating: 0, count: 256)
        var visited = [Int](repeating: 0, count: 256)
        var epoch = 0
        for order in orders {
            var position = origin
            var painted = initial.painted
            var result: [MoveDirection] = []
            result.reserveCapacity(openCells.count)
            while painted != graph.open {
                epoch += 1
                queue.removeAll(keepingCapacity: true)
                queue.append(position)
                visited[position] = epoch
                var index = 0
                var found: Int?
                search: while index < queue.count {
                    let source = queue[index]
                    index += 1
                    for slot in order {
                        let id = source * 4 + slot
                        guard let edge = graph.edges[id] else { continue }
                        // Every edge before this one followed an already
                        // painted corridor, so only this mask can add cells.
                        if painted | edge.mask != painted {
                            painted |= edge.mask
                            found = id
                            break search
                        }
                        if visited[edge.destination] != epoch {
                            visited[edge.destination] = epoch
                            parent[edge.destination] = id
                            queue.append(edge.destination)
                        }
                    }
                }
                guard var id = found, let edge = graph.edges[id] else { return nil }
                let offset = result.count
                result.append(directions[id % 4])
                while id / 4 != position {
                    id = parent[id / 4]
                    result.append(directions[id % 4])
                }
                result[offset...].reverse()
                position = edge.destination
            }
            if best == nil || result.count < best!.count { best = result }
        }
        return best
    }

    // Indices into MazeSolver.directionOrder. Preserve each generated route's tie order.
    private static let orders = [[0, 1, 2, 3], [3, 2, 1, 0], [1, 3, 0, 2], [2, 0, 3, 1]]

    private static func shortestRoute(
        openCells: Set<GridCell>, start: GridCell, graph: [GridCell: [MazeSlide]], limit: Int
    ) -> [MoveDirection]? {
        let cells = openCells.sorted()
        let bits = Dictionary(uniqueKeysWithValues: cells.enumerated().map { ($1, UInt64(1) << $0) })
        let stops = graph.keys.sorted()
        let indices = Dictionary(uniqueKeysWithValues: stops.enumerated().map { ($1, $0) })
        let edges = stops.map { stop in
            graph[stop, default: []].map { slide in
                (destination: indices[slide.destination]!,
                 mask: slide.cells.reduce(UInt64(0)) { $0 | bits[$1]! }, direction: slide.direction)
            }
        }
        let goal = (UInt64(1) << cells.count) - 1
        let initial = SearchState(stop: indices[start]!, painted: bits[start]!)
        var nodes = [SearchNode(state: initial, parent: -1, direction: nil)]
        var visited: Set<SearchState> = [initial]
        var index = 0
        while index < nodes.count {
            let node = nodes[index]
            for edge in edges[node.state.stop] {
                let state = SearchState(stop: edge.destination, painted: node.state.painted | edge.mask)
                guard visited.insert(state).inserted else { continue }
                if state.painted == goal {
                    var route = [edge.direction]
                    var previous = index
                    while let direction = nodes[previous].direction {
                        route.append(direction)
                        previous = nodes[previous].parent
                    }
                    return route.reversed()
                }
                guard nodes.count < limit else { return nil }
                nodes.append(SearchNode(state: state, parent: index, direction: edge.direction))
            }
            index += 1
        }
        return nil
    }
}
