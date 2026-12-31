/// Live hints use the first tie order. Generation tries all four and keeps the shortest.
struct MazeRoutePlanner {
    private struct SearchNode {
        let state: MazeRouteState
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
        let origin = initial.stop
        let capacity = MazeRouteState.cellCount(in: graph.open)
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
            segment: while painted != graph.open {
                epoch += 1
                queue.removeAll(keepingCapacity: true)
                queue.append(position)
                visited[position] = epoch
                var index = 0
                while index < queue.count {
                    let source = queue[index]
                    index += 1
                    for slot in order {
                        let id = source * 4 + slot
                        guard let edge = graph.edges[id] else { continue }
                        // Only the final swipe in a BFS segment adds paint.
                        if painted | edge.mask != painted {
                            painted |= edge.mask
                            appendSegment(endingAt: id, from: position, parents: parent, to: &result)
                            position = edge.destination
                            continue segment
                        }
                        if visited[edge.destination] != epoch {
                            visited[edge.destination] = epoch
                            parent[edge.destination] = id
                            queue.append(edge.destination)
                        }
                    }
                }
                return nil
            }
            if !improve { return result }
            if result.count < (best?.count ?? .max) { best = result }
        }
        return best
    }

    private static func appendSegment(endingAt id: Int, from origin: Int, parents: [Int], to route: inout [MoveDirection]) {
        let offset = route.count
        var step = id
        route.append(MazeSolver.directionOrder[step % 4])
        while step / 4 != origin {
            step = parents[step / 4]
            route.append(MazeSolver.directionOrder[step % 4])
        }
        route[offset...].reverse()
    }

    // Indices into MazeSolver.directionOrder. Preserve each generated route's tie order.
    private static let orders = [[0, 1, 2, 3], [3, 2, 1, 0], [1, 3, 0, 2], [2, 0, 3, 1]]

    private static func shortestRoute(
        graph: MazeSlideGraph, from initial: MazeRouteState, limit: Int
    ) -> [MoveDirection]? {
        var nodes = [SearchNode(state: initial, parent: -1, direction: nil)]
        var visited: Set<MazeRouteState> = [initial]
        var index = 0
        while index < nodes.count {
            let node = nodes[index]
            for (slot, direction) in MazeSolver.directionOrder.enumerated() {
                guard let edge = graph.edges[node.state.stop * 4 + slot] else { continue }
                let state = MazeRouteState(stop: edge.destination, painted: node.state.painted | edge.mask)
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
