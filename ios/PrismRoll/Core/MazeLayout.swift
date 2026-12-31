struct MazeLayout: Sendable {
    let cells: Set<GridCell>
    let start: GridCell
    let route: [MoveDirection]
    let topology: MazeTopology

    static func generate(difficulty: MazeDifficulty, seed: UInt64) -> MazeLayout {
        let size = difficulty.size
        var random = SeededGenerator(seed: seed)
        var selected: MazeLayout?
        var bestScore = Int.min
        var qualifyingCandidates = 0
        let baseline = size > 5 ? MazeFallbackLayouts.make(
            size: size, orientation: random.integer(lessThan: 8),
            variant: random.integer(lessThan: MazeFallbackLayouts.variantCount(size: size))
        ) : nil

        // Pack one board in four words. Keep the original draw count and order
        // even when a mutation hits the start or a previously drawn cell.
        let baselineMask = baseline.flatMap { MazeRouteState.mask(for: $0.cells) }
        for attempt in 0..<(size == 5 ? 48 : 32) {
            var mask = SIMD4<UInt64>.zero
            var preferredStart: GridCell?
            if attempt >= 4, !attempt.isMultiple(of: 4), let baseline, let baselineMask {
                preferredStart = baseline.start
                for _ in 0..<(1 + random.integer(lessThan: 3)) {
                    let index = random.integer(lessThan: size) * 16 + random.integer(lessThan: size)
                    guard index != baseline.start.maskIndex else { continue }
                    mask[index / 64] |= UInt64(1) << (index % 64)
                }
                mask ^= baselineMask
            } else {
                let density = [66, 72, 78, 74][attempt % 4]
                for row in 0..<size {
                    var bits: UInt64 = 0
                    for column in 0..<size where random.integer(lessThan: 100) < density {
                        bits |= UInt64(1) << column
                    }
                    mask[row / 4] |= bits << ((row % 4) * 16)
                }
            }
            guard let layout = candidate(mask: mask, difficulty: difficulty,
                                         preferredStart: preferredStart, excluding: baselineMask)
            else { continue }
            qualifyingCandidates += 1
            let score = difficulty.score(layout)
            if score > bestScore {
                bestScore = score
                selected = layout
            }
            if attempt >= 11 && qualifyingCandidates >= (size == 5 ? 3 : 2) { break }
        }
        return selected ?? baseline ?? MazeFallbackLayouts.make(size: size, orientation: random.integer(lessThan: 8))
    }

    static func candidate(cells: Set<GridCell>, difficulty: MazeDifficulty, preferredStart: GridCell? = nil) -> MazeLayout? {
        guard let mask = MazeRouteState.mask(for: cells, width: difficulty.size, height: difficulty.size) else { return nil }
        return candidate(mask: mask, difficulty: difficulty, preferredStart: preferredStart, excluding: nil)
    }

    private static func candidate(mask: SIMD4<UInt64>, difficulty: MazeDifficulty, preferredStart: GridCell?,
                                  excluding baseline: SIMD4<UInt64>?) -> MazeLayout? {
        guard MazeRouteState.cellCount(in: mask) >= difficulty.minimumOpenCells else { return nil }
        let candidate = MazeSlideGraph(open: mask)
        guard let region = candidate.region(), region.mask != baseline else { return nil }
        let size = difficulty.size
        let open = region.mask
        guard difficulty.accepts(open) else { return nil }
        let start = preferredStart ?? GridCell(row: region.start / 16, column: region.start % 16)
        guard (0..<size).contains(start.row), (0..<size).contains(start.column) else { return nil }
        let origin = start.maskIndex
        guard open[origin / 64] & (UInt64(1) << (origin % 64)) != 0 else { return nil }
        // Removing cells can change wall stops. Rebuild only after a trim.
        let graph = open == mask ? candidate : MazeSlideGraph(open: open)
        guard graph.region(from: origin)?.mask == open else { return nil }
        let topology = MazeTopology(graph: graph, start: start)
        guard difficulty.accepts(topology),
              let route = MazeRoutePlanner.route(graph: graph, start: start, size: size),
              difficulty.moves.contains(route.count) else { return nil }
        return MazeLayout(cells: MazeRouteState.cells(in: open), start: start, route: route, topology: topology)
    }
}
