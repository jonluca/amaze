import Foundation

/// A shortest route is also a proof for every state along the way.
actor MazeMinimumMoveCache {
    static let shared = MazeMinimumMoveCache()
    private typealias Route = [MoveDirection]
    private typealias Waiter = CheckedContinuation<Route?, Never>

    private struct Grid: Equatable {
        let width: Int
        let height: Int
        let open: SIMD4<UInt64>
    }

    private struct Key: Equatable {
        let grid: Grid
        let state: MazeRouteState

        init?(_ level: MazeLevel, _ position: GridCell, _ painted: Set<GridCell>) {
            guard let open = MazeRouteState.mask(for: level.openCells, width: level.width, height: level.height),
                  let state = MazeRouteState(position: position, painted: painted) else { return nil }
            grid = Grid(width: level.width, height: level.height, open: open)
            self.state = state
        }
    }

    private struct Proof {
        let route: [MoveDirection]
        let offsets: [MazeRouteState: Int]

        func solution(at state: MazeRouteState) -> Route? {
            guard let index = offsets[state] else { return nil }
            return Array(route[index...])
        }
    }

    private struct Entry {
        let grid: Grid
        var proofs: [Proof] = []
    }

    private struct Job {
        enum Phase: Equatable {
            case background, interactive
            case running(Task<Void, Never>)
        }

        let id = UUID()
        let key: Key
        let level: MazeLevel
        var phase = Phase.background
        var waiters: [UUID: Waiter] = [:]
    }

    private var entries: [Entry] = []
    private var jobs: [Job] = []
    private var running = 0
    private let useBundledRoutes: Bool
    private let solver: @Sendable (MazeLevel, GridCell, Set<GridCell>) -> MazeNativeOptimizer.Result

    init(
        useBundledRoutes: Bool = true,
        solver: @escaping @Sendable (MazeLevel, GridCell, Set<GridCell>) -> MazeNativeOptimizer.Result = {
            level, position, painted in
            MazeNativeOptimizer.solve(level: level, position: position, painted: painted,
                                      isCancelled: { Task.isCancelled })
        }
    ) {
        self.useBundledRoutes = useBundledRoutes
        self.solver = solver
    }

    var pendingRequestCount: Int { jobs.reduce(0) { $0 + $1.waiters.count } }

    func minimumMoves(for level: MazeLevel) async -> Int? {
        guard !Task.isCancelled else { return nil }
        if let moves = MazePerfectMoveCatalog.minimumMoves(for: level) { return moves }
        return await request(level, level.start, [level.start], interactive: false)?.count
    }

    func cachedMinimumMoves(for level: MazeLevel) -> Int? {
        MazePerfectMoveCatalog.minimumMoves(for: level)
            ?? cachedSolution(for: level, position: level.start, painted: [level.start])?.count
    }

    func cachedSolution(
        for level: MazeLevel, position: GridCell, painted: Set<GridCell>
    ) -> [MoveDirection]? {
        Key(level, position, painted).flatMap(lookup)
    }

    func solution(
        for level: MazeLevel, position: GridCell, painted: Set<GridCell>
    ) async -> [MoveDirection]? {
        await request(level, position, painted, interactive: true)
    }

    private func request(
        _ level: MazeLevel, _ position: GridCell, _ painted: Set<GridCell>, interactive: Bool
    ) async -> Route? {
        guard !Task.isCancelled, let key = Key(level, position, painted) else { return nil }
        if let cached = lookup(key) { return Task.isCancelled ? nil : cached }
        if useBundledRoutes, position == level.start, painted == [position],
           let opening = MazePerfectMoveCatalog.openingProof(for: level), !Task.isCancelled {
            remember(key.grid, route: opening.route, states: opening.states)
            return opening.route
        }

        let waiter = UUID()
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: Waiter) in
                guard !Task.isCancelled else { return continuation.resume(returning: nil) }
                let index = jobs.firstIndex { $0.key == key } ?? jobs.count
                if index == jobs.count { jobs.append(Job(key: key, level: level)) }
                jobs[index].waiters[waiter] = continuation
                if interactive, jobs[index].phase == .background { jobs[index].phase = .interactive }
                startAvailableWork()
            }
        } onCancel: {
            Task { await self.cancel(key: key, waiter: waiter) }
        }
        // Completion and cancellation can race for the actor.
        return Task.isCancelled ? nil : result
    }

    private func startAvailableWork() {
        while running < 2 {
            let next = jobs.firstIndex { $0.phase == .interactive } ?? jobs.firstIndex { $0.phase == .background }
            guard let index = next else { return }
            let job = jobs[index]
            running += 1
            jobs[index].phase = .running(Task.detached(priority: .userInitiated) {
                [solver, state = job.key.state, level = job.level, id = job.id] in
                let result = solver(level, state.position, MazeRouteState.cells(in: state.painted))
                await self.finish(id: id, result: result)
            })
        }
    }

    private func cancel(key: Key, waiter: UUID) {
        guard let index = jobs.firstIndex(where: { $0.key == key }),
              let continuation = jobs[index].waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(returning: nil)
        guard jobs[index].waiters.isEmpty else { return }
        // Cancelled native work holds its slot until it actually returns.
        if case let .running(task) = jobs.remove(at: index).phase { task.cancel() }
    }

    private func finish(id: UUID, result: MazeNativeOptimizer.Result) {
        running -= 1
        defer { startAvailableWork() }
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs.remove(at: index)
        guard case let .optimal(route) = result else {
            for waiter in job.waiters.values { waiter.resume(returning: nil) }
            return
        }
        var state = job.key.state
        var states = [state]
        for direction in route.prefix(256) {
            guard state.advance(direction, in: job.key.grid.open) else { break }
            states.append(state)
        }
        remember(job.key.grid, route: route, states: states)
        for waiter in job.waiters.values { waiter.resume(returning: route) }
    }

    private func lookup(_ key: Key) -> Route? {
        guard let index = entries.lastIndex(where: { $0.grid == key.grid }) else { return nil }
        for i in entries[index].proofs.indices.reversed() {
            guard let result = entries[index].proofs[i].solution(at: key.state) else { continue }
            var entry = entries.remove(at: index)
            entry.proofs.append(entry.proofs.remove(at: i))
            entries.append(entry)
            return result
        }
        return nil
    }

    private func remember(_ grid: Grid, route: [MoveDirection], states: [MazeRouteState]) {
        var offsets = [MazeRouteState: Int](minimumCapacity: states.count)
        for (index, state) in states.enumerated() { offsets[state] = index }
        let proof = Proof(route: route, offsets: offsets)
        let index = entries.lastIndex { $0.grid == grid }
        var entry = index.map { entries.remove(at: $0) } ?? Entry(grid: grid)
        entry.proofs.append(proof)
        // Evict entire proofs, so retained storage is exactly the sum of their routes.
        var count = entry.proofs.reduce(0) { $0 + $1.offsets.count }
        var moves = entry.proofs.reduce(0) { $0 + $1.route.count }
        while count > 512 || moves > 65_536 {
            let old = entry.proofs.removeFirst()
            count -= old.offsets.count
            moves -= old.route.count
        }
        if entries.count == 32 { entries.removeFirst() }
        entries.append(entry)

        // A newly proved suffix can satisfy a queued request without a worker.
        for i in jobs.indices.reversed() where jobs[i].key.grid == grid {
            if case .running = jobs[i].phase { continue }
            guard let suffix = proof.solution(at: jobs[i].key.state) else { continue }
            for waiter in jobs.remove(at: i).waiters.values { waiter.resume(returning: suffix) }
        }
    }
}
