import CPrismOptimizer

/// Exact native optimization. Call from the cache actor or another background
/// task: difficult boards keep solving until proved, cancelled, or failed.
enum MazeNativeOptimizer {
    enum Result: Equatable, Sendable {
        case optimal([MoveDirection])
        case infeasible
        case cancelled
        case failure

        var minimum: Int? {
            guard case let .optimal(route) = self else { return nil }
            return route.count
        }
    }

    private final class CallbackContext {
        let isCancelled: @Sendable () -> Bool
        init(isCancelled: @escaping @Sendable () -> Bool) { self.isCancelled = isCancelled }
    }

    static func solve(
        level: MazeLevel,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> Result {
        solve(level: level, position: level.start, painted: [level.start], isCancelled: isCancelled)
    }

    /// Returns the exact number of additional swipes from this paint state.
    static func solve(
        level: MazeLevel,
        position: GridCell,
        painted: Set<GridCell>,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> Result {
        guard !isCancelled() else { return .cancelled }
        guard painted.contains(position), painted.isSubset(of: level.openCells),
              MazeRouteState.mask(for: level.openCells, width: level.width, height: level.height) != nil
        else { return .failure }

        func bitmap(_ cells: Set<GridCell>) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: level.width * level.height)
            for cell in cells { bytes[cell.row * level.width + cell.column] = 1 }
            return bytes
        }
        let directions = MazeSolver.directionOrder
        let hint = position == level.start ? level.solution.map { UInt8($0.slot) } : []
        guard hint.count <= Int(Int32.max) else { return .failure }
        var nativeRoute = [UInt8](repeating: 0, count: Int(PrismOptimizerMaximumRouteCount))
        let context = CallbackContext(isCancelled: isCancelled)
        // Native callbacks run synchronously on this solving thread. This keeps
        // Task cancellation attached to its original task throughout the call.
        let result = withExtendedLifetime(context) {
            PrismOptimizerSolveState(
                Int32(level.width), Int32(level.height), bitmap(level.openCells),
                Int32(position.row * level.width + position.column), bitmap(painted),
                hint, Int32(hint.count),
                { pointer in
                    guard let pointer else { return 1 }
                    let context = Unmanaged<CallbackContext>.fromOpaque(pointer).takeUnretainedValue()
                    return context.isCancelled() ? 1 : 0
                }, Unmanaged.passUnretained(context).toOpaque(),
                &nativeRoute, Int32(PrismOptimizerMaximumRouteCount)
            )
        }
        guard !isCancelled() else { return .cancelled }
        switch result.status {
        case PrismOptimizerStatusCancelled: return .cancelled
        case PrismOptimizerStatusInfeasible: return .infeasible
        case PrismOptimizerStatusOptimal:
            guard result.minimum_moves >= 0, result.minimum_moves == result.route_count,
                  Int(result.route_count) <= nativeRoute.count else { return .failure }
        default: return .failure
        }

        // Independently replay the C++ result through the actual game rules.
        // No native incumbent or numerical rounding alone can supply a target.
        let codes = nativeRoute.prefix(Int(result.route_count))
        guard codes.allSatisfy({ Int($0) < directions.count }) else { return .failure }
        let route = codes.map { directions[Int($0)] }
        let valid = MazeSolver.covers(route, from: position, painted: painted, in: level.openCells,
                                      isCancelled: isCancelled)
        guard !isCancelled() else { return .cancelled }
        return valid ? .optimal(route) : .failure
    }
}
