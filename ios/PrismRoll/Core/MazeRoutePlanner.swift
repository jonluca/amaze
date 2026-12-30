/// Live hints use the first tie order. Generation tries all four and keeps the shortest.
struct MazeRoutePlanner {
    private struct SearchState: Hashable {
        let stop: Int
        let painted: SIMD4<UInt64>
    }

    private struct SearchNode {
        let state: SearchState
        let parent: Int
        let direction: MoveDirection?
    }

    static func route(graph: MazeSlideGraph, start: GridCell, size: Int) -> [MoveDirection]? {
        guard let initial = MazeRouteState(position: start, painted: [start]) else { return nil }
        if size <= 6, let route = shortestRoute(graph: graph, from: initial, limit: 10_000) {
            return route
        }
        return greedyRoute(graph: graph, from: initial, improve: true)
    }

    static func greedyRoute(graph: MazeSlideGraph, from initial: MazeRouteState, improve: Bool = false) -> [MoveDirection]? {
        let origin = initial.position.maskIndex
        let capacity = MazeRouteState.cellCount(in: graph.open)
        let directions = MazeSolver.directionOrder
        var best: [MoveDirection]?
        var queue = [Int]()
        queue.reserveCapacity(capacity)
        var parent = [Int](repeating: 0, count: 256)
        var visited = [Int](repeating: 0, count: 256)
        var epoch = 0
        for order in orders {
            var position = origin
            var painted = initial.painted
            var result: [MoveDirection] = []
            result.reserveCapacity(capacity)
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
            if !improve { return result }
            if result.count < (best?.count ?? .max) { best = result }
        }
        return best
    }

    // Indices into MazeSolver.directionOrder. Preserve each generated route's tie order.
    private static let orders = [[0, 1, 2, 3], [3, 2, 1, 0], [1, 3, 0, 2], [2, 0, 3, 1]]

    private static func shortestRoute(
        graph: MazeSlideGraph, from start: MazeRouteState, limit: Int
    ) -> [MoveDirection]? {
        let initial = SearchState(stop: start.position.maskIndex, painted: start.painted)
        var nodes = [SearchNode(state: initial, parent: -1, direction: nil)]
        var visited: Set<SearchState> = [initial]
        var index = 0
        while index < nodes.count {
            let node = nodes[index]
            for (slot, direction) in MazeSolver.directionOrder.enumerated() {
                guard let edge = graph.edges[node.state.stop * 4 + slot] else { continue }
                let state = SearchState(stop: edge.destination, painted: node.state.painted | edge.mask)
                guard visited.insert(state).inserted else { continue }
                if state.painted == graph.open {
                    var route = [direction]
                    var previous = index
                    while let direction = nodes[previous].direction {
                        route.append(direction)
                        previous = nodes[previous].parent
                    }
                    return route.reversed()
                }
                guard nodes.count < limit else { return nil }
                nodes.append(SearchNode(state: state, parent: index, direction: direction))
            }
            index += 1
        }
        return nil
    }
}
