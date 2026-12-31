import Foundation

/// Tracks one finger from the opening swipe through held turns.
struct SwipeStroke {
    private var origin: CGPoint
    private var lastDirection: MoveDirection?
    private var lastTimestamp = -TimeInterval.infinity
    var hasEmitted: Bool { lastDirection != nil }
    static let threshold: CGFloat = 8
    private static let turnThreshold: CGFloat = 24

    init(origin: CGPoint) {
        self.origin = origin
    }

    mutating func direction(at point: CGPoint, ending: Bool = false) -> MoveDirection? {
        let dx = point.x - origin.x, dy = point.y - origin.y
        guard dx.isFinite, dy.isFinite else { return nil }
        let major = max(abs(dx), abs(dy)), minor = min(abs(dx), abs(dy))
        let moved = dx * dx + dy * dy >= Self.threshold * Self.threshold
        let direction: MoveDirection = abs(dx) > abs(dy)
            ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)

        if let lastDirection {
            // Lift-off spikes never turn. Follow straight and diagonal drift so
            // the next deliberate corner starts from the new finger position.
            guard !ending else { return nil }
            if direction == lastDirection || (major < minor * 2 && moved) {
                origin = point
                return nil
            }
            guard major >= Self.turnThreshold else { return nil }
        } else {
            // Resolve ambiguous flicks by their dominant axis only on release.
            guard ending ? moved : major - minor >= Self.threshold else { return nil }
        }
        lastDirection = direction
        origin = point
        return direction
    }

    mutating func consume<Contact>(_ samples: [SwipeSample<Contact>], ending: Bool,
                                   emit: (MoveDirection, TimeInterval) -> Void) {
        let ordered = samples.count == 1 ? samples : samples.sorted { $0.timestamp < $1.timestamp }
        guard let latest = ordered.last else { return }
        if hasEmitted {
            // Ignore replayed history and every copy of the release coordinate.
            for sample in ordered where sample.timestamp > lastTimestamp {
                if ending, sample.timestamp == latest.timestamp { break }
                if let direction = direction(at: sample.point) { emit(direction, sample.timestamp) }
            }
            lastTimestamp = max(lastTimestamp, latest.timestamp)
            return
        }

        // Pick the newest clear sample, timestamped by its first confident evidence.
        let original = self
        for sample in ordered.reversed() {
            guard let direction = direction(at: sample.point, ending: ending) else { continue }
            let firstMatch = ordered.first {
                var probe = original
                return probe.direction(at: $0.point) == direction
            }
            emit(direction, firstMatch?.timestamp ?? sample.timestamp)
            origin = latest.point
            lastTimestamp = latest.timestamp
            break
        }
    }
}
