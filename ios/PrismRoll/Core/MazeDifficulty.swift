struct MazeDifficulty: Sendable {
    // One row per side length, starting at five. Limited and timed games advance one row.
    private static let curve: [(through: Int, moves: ClosedRange<Int>, target: Int,
                                segments: Int, decisions: Int, returns: Int, deadEnds: Int)] = [
        (1, 7...8, 8, 5, 2, 0, 2),
        (3, 12...22, 18, 8, 4, 1, 3),
        (6, 18...30, 24, 10, 6, 2, 3),
        (9, 24...38, 31, 13, 8, 2, 3),
        (14, 30...46, 39, 16, 11, 3, 4),
        (21, 38...56, 47, 19, 14, 4, 4),
        (29, 46...66, 56, 22, 17, 5, 4),
        (41, 55...78, 66, 25, 20, 6, 5),
        (55, 64...90, 77, 28, 24, 6, 5),
        (74, 73...104, 88, 31, 28, 7, 6),
        (99, 82...118, 99, 35, 32, 8, 6),
        (.max, 90...140, 112, 38, 36, 9, 7)
    ]

    let size: Int
    let moves: ClosedRange<Int>
    let minimumOpenCells: Int
    private let target: Int
    private let segments: Int
    private let decisions: Int
    private let returns: Int
    private let deadEnds: Int

    init(number: Int, mode: GameMode) {
        let classic = Self.curve.prefix { number > $0.through }.count
        let index = min(Self.curve.count - 1, classic + (mode == .endless ? 0 : 1))
        let row = Self.curve[index]
        let milestones = mode == .endless ? [150, 200] : [100, 150]
        let maturity = milestones.prefix { number >= $0 }.count
        size = index + 5
        moves = (row.moves.lowerBound + maturity * 6)...row.moves.upperBound
        target = row.target + maturity * 6
        segments = row.segments + maturity * 2
        decisions = row.decisions + maturity * 3
        returns = row.returns + maturity * 2
        deadEnds = row.deadEnds + maturity
        minimumOpenCells = (size * size * (50 + maturity * 3) + 99) / 100
    }

    func accepts(_ layout: MazeLayout) -> Bool {
        guard let open = MazeRouteState.mask(for: layout.cells, width: size, height: size) else { return false }
        return moves.contains(layout.route.count) && accepts(open) && accepts(layout.topology)
    }

    // Check area and all four borders before building a cell set.
    func accepts(_ open: SIMD4<UInt64>) -> Bool {
        let last = size - 1
        let columns = open[0] | open[1] | open[2] | open[3]
        let left: UInt64 = 0x0001_0001_0001_0001
        return (minimumOpenCells..<(size * size)).contains(MazeRouteState.cellCount(in: open))
            && open[0] & 0xffff != 0 && (open[last / 4] >> (16 * (last % 4))) & 0xffff != 0
            && columns & left != 0 && columns & (left << last) != 0
    }

    func accepts(_ topology: MazeTopology) -> Bool {
        topology.minimumSegments >= segments && topology.decisionStops >= decisions
            && topology.deadEnds >= deadEnds && topology.minimumRevisitedSteps >= returns
    }

    func score(_ layout: MazeLayout) -> Int {
        layout.topology.minimumSegments * 16 + layout.topology.decisionStops * 3
            + min(layout.topology.minimumRevisitedSteps, 10) * 4
            - abs(layout.route.count - target) * 2
    }
}
