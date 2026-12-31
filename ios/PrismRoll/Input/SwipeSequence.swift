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
        let direction = strokes[contact]?.direction(at: point, ending: true)
        if direction != nil { hasEmitted = true }
        cancel(contact)
        return direction
    }

    mutating func consume(_ samples: [SwipeSample<ContactID>], ending: Bool = false) -> [MoveDirection] {
        guard let first = samples.first else { return [] }
        var recognized: [(direction: MoveDirection, timestamp: TimeInterval)] = []

        func process(_ contact: ContactID, _ history: [SwipeSample<ContactID>]) {
            strokes[contact]?.consume(history, ending: ending) { recognized.append(($0, $1)) }
            if ending { cancel(contact) }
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
