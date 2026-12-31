import UIKit

/// A window observer, not a hit-test overlay: taps reach their original targets.
@MainActor
final class GameplaySwipeGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onSwipe: (MoveDirection, UUID) -> Void = { _, _ in }
    weak var gameplayHost: UIView?
    private var sessionID = UUID()
    private var strokeSessionID: UUID?
    private var sequence = SwipeSequence<ObjectIdentifier>()

    init() {
        super.init(target: nil, action: nil)
        delegate = self
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    func configure(enabled: Bool, sessionID: UUID, onSwipe: @escaping (MoveDirection, UUID) -> Void) {
        if self.sessionID != sessionID || !enabled {
            // Changing session cancels a finger already down during a reset/modal.
            isEnabled = false
            clearSequence()
            self.sessionID = sessionID
        }
        self.onSwipe = onSwipe
        isEnabled = enabled
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isEnabled else { return }
        for touch in touches {
            sequence.begin(ObjectIdentifier(touch), at: touch.location(in: view))
        }
        strokeSessionID = sessionID
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        consumeSamples(from: touches, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        consumeSamples(from: touches, event: event, ending: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard sequence.hasActiveContacts else { return }
        for touch in touches { sequence.cancel(ObjectIdentifier(touch)) }
        guard !sequence.hasActiveContacts else { return }
        state = sequence.hasEmitted ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        clearSequence()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let window = view as? UIWindow else { return false }
        return GameplayTouchPolicy.allowsSwipe(startingIn: touch.view, window: window, gameplayHost: gameplayHost)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    private func consumeSamples(from touches: Set<UITouch>, event: UIEvent, ending: Bool = false) {
        guard isEnabled, let expectedSessionID = strokeSessionID, expectedSessionID == sessionID else { return }
        var samples: [SwipeSample<ObjectIdentifier>] = []
        for touch in touches {
            let contact = ObjectIdentifier(touch)
            guard sequence.contains(contact) else { continue }
            func record(_ sample: UITouch) {
                samples.append(SwipeSample(contact: contact, point: sample.location(in: view), timestamp: sample.timestamp))
            }
            event.coalescedTouches(for: touch)?.forEach(record)
            record(touch) // Include lift-off even if UIKit omitted it from the history.
        }
        guard !samples.isEmpty else { return }
        for direction in sequence.consume(samples, ending: ending) {
            guard isEnabled, strokeSessionID == expectedSessionID else { return }
            state = state == .possible ? .began : .changed
            onSwipe(direction, expectedSessionID)
        }
        guard ending, isEnabled, strokeSessionID == expectedSessionID, !sequence.hasActiveContacts else { return }
        state = sequence.hasEmitted ? .ended : .failed
    }

    private func clearSequence() {
        sequence = SwipeSequence()
        strokeSessionID = nil
    }
}
