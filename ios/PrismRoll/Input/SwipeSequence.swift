import Foundation

/// Tracks each finger independently, including overlapping short flicks.
struct SwipeSequence<ContactID: Hashable> {
    private var strokes: [ContactID: SwipeStroke] = [:]
    private(set) var hasEmitted = false

    var hasActiveContacts: Bool { !strokes.isEmpty }

    func contains(_ contact: ContactID) -> Bool { strokes[contact] != nil }

    @discardableResult
    mutating func begin(_ contact: ContactID, at point: CGPoint) -> Bool {
        guard strokes[contact] == nil else { return false }
        strokes[contact] = SwipeStroke(origin: point)
        return true
    }

    mutating func direction(for contact: ContactID, at point: CGPoint) -> MoveDirection? {
        guard let direction = strokes[contact]?.direction(at: point) else { return nil }
        hasEmitted = true
        return direction
    }

    mutating func end(_ contact: ContactID, at point: CGPoint) -> MoveDirection? {
        // Some short flicks have only a begin and an end sample.
        let direction = strokes[contact]?.finish(at: point)
        if direction != nil { hasEmitted = true }
        cancel(contact)
        return direction
    }

    mutating func consume(_ samples: [SwipeSample<ContactID>], ending: Bool = false) -> [MoveDirection] {
        guard let first = samples.first else { return [] }
        var recognized: [(direction: MoveDirection, timestamp: TimeInterval)] = []

        func process(_ contact: ContactID, _ history: [SwipeSample<ContactID>]) {
            guard var stroke = strokes[contact] else { return }
            defer { strokes[contact] = ending ? nil : stroke }
            let ordered = history.count == 1 ? history : history.sorted { $0.timestamp < $1.timestamp }
            guard let latest = ordered.last else { return }
            if stroke.hasEmitted {
                // Ignore replayed history and every copy of the release coordinate.
                for sample in ordered where sample.timestamp > stroke.lastTimestamp {
                    if ending, sample.timestamp == latest.timestamp { break }
                    if let direction = stroke.direction(at: sample.point) {
                        recognized.append((direction, sample.timestamp))
                    }
                }
                stroke.lastTimestamp = max(stroke.lastTimestamp, latest.timestamp)
                return
            }

            // Prefer the newest clear sample. Earlier history can still reveal
            // an out-and-back flick, even when lift-off was at the origin.
            let original = stroke
            for sample in ordered.reversed() {
                let direction = ending ? stroke.finish(at: sample.point) : stroke.direction(at: sample.point)
                guard let direction else { continue }
                // Order overlapping swipes by their first confident evidence.
                let firstMatch = ordered.first {
                    var probe = original
                    return probe.direction(at: $0.point) == direction
                }
                recognized.append((direction, firstMatch?.timestamp ?? sample.timestamp))
                stroke.continueTracking(at: latest.point)
                stroke.lastTimestamp = latest.timestamp
                break
            }
        }

        if samples.allSatisfy({ $0.contact == first.contact }) {
            process(first.contact, samples)
        } else {
            var groups = Dictionary(grouping: samples, by: \.contact)
            for sample in samples {
                if let history = groups.removeValue(forKey: sample.contact) { process(sample.contact, history) }
            }
            recognized.sort { $0.timestamp < $1.timestamp }
        }
        if !recognized.isEmpty { hasEmitted = true }
        return recognized.map(\.direction)
    }

    mutating func cancel(_ contact: ContactID) {
        strokes[contact] = nil
    }
}
