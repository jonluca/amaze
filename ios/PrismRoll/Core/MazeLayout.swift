struct MazeLayout: Sendable {
    let cells: Set<GridCell>
    let start: GridCell
    let route: [MoveDirection]
    let topology: MazeTopology

    static func candidate(cells: Set<GridCell>, difficulty: MazeDifficulty, preferredStart: GridCell? = nil) -> MazeLayout? {
        guard let mask = MazeRouteState.mask(for: cells, width: difficulty.size, height: difficulty.size) else { return nil }
        return candidate(mask: mask, difficulty: difficulty, preferredStart: preferredStart, excluding: nil)
    }

    static func candidate(mask: SIMD4<UInt64>, difficulty: MazeDifficulty, preferredStart: GridCell?,
                          excluding baseline: SIMD4<UInt64>?) -> MazeLayout? {
        guard MazeRouteState.cellCount(in: mask) >= difficulty.minimumOpenCells else { return nil }
        let candidate = MazeSlideGraph(open: mask)
        guard let region = candidate.region(), region.mask != baseline else { return nil }
        let size = difficulty.size
        let open = region.mask
        let total = MazeRouteState.cellCount(in: open)
        // Reject regions that miss a border before building a cell set.
        let last = size - 1
        let columns = open[0] | open[1] | open[2] | open[3]
        let left: UInt64 = 0x0001_0001_0001_0001
        guard total >= difficulty.minimumOpenCells, total < size * size,
              open[0] & 0xffff != 0, (open[last / 4] >> (16 * (last % 4))) & 0xffff != 0,
              columns & left != 0, columns & (left << last) != 0 else { return nil }
        let start = preferredStart ?? GridCell(row: region.start / 16, column: region.start % 16)
        guard (0..<size).contains(start.row), (0..<size).contains(start.column) else { return nil }
        let origin = start.row * 16 + start.column
        guard open[origin / 64] & (UInt64(1) << (origin % 64)) != 0 else { return nil }
        // Removing cells can change wall stops. Rebuild only after a trim.
        let graph = open == mask ? candidate : MazeSlideGraph(open: open)
        guard graph.region(from: origin)?.mask == open else { return nil }
        let topology = MazeTopology(graph: graph, start: start)
        guard topology.minimumSegments >= difficulty.minimumSegments,
              topology.decisionStops >= difficulty.minimumDecisions,
              topology.deadEnds >= difficulty.minimumDeadEnds,
              topology.minimumRevisitedSteps >= difficulty.minimumReturns else { return nil }
        let cells = MazeRouteState.cells(in: open)
        guard let route = MazeRoutePlanner.route(openCells: cells, start: start,
                exactStateLimit: size <= 6 ? 10_000 : 0, preparedGraph: graph) else { return nil }
        let layout = MazeLayout(cells: cells, start: start, route: route, topology: topology)
        return difficulty.accepts(layout) ? layout : nil
    }
}
