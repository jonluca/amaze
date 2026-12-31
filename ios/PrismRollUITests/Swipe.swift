import XCTest

/// UI expectations stay independent of the app's input recognizer.
enum Swipe: String, CaseIterable {
    case up = "Swipe up", down = "Swipe down", left = "Swipe left", right = "Swipe right"

    init(hint: String) throws {
        self = try XCTUnwrap(Self(rawValue: hint), "Missing direction: \(hint)")
    }

    var reverse: Swipe {
        switch self {
        case .up: .down
        case .down: .up
        case .left: .right
        case .right: .left
        }
    }

    @MainActor
    func perform(on board: XCUIElement, velocity: XCUIGestureVelocity = .fast) {
        switch self {
        case .up: board.swipeUp(velocity: velocity)
        case .down: board.swipeDown(velocity: velocity)
        case .left: board.swipeLeft(velocity: velocity)
        case .right: board.swipeRight(velocity: velocity)
        }
    }

    func offset(_ distance: CGFloat, drift: CGFloat = 0) -> CGVector {
        switch self {
        case .up: CGVector(dx: drift, dy: -distance)
        case .down: CGVector(dx: drift, dy: distance)
        case .left: CGVector(dx: -distance, dy: drift)
        case .right: CGVector(dx: distance, dy: drift)
        }
    }

    @MainActor
    func flick(from origin: XCUICoordinate, distance: CGFloat, drift: CGFloat = 0,
               count: Int = 1, duration: TimeInterval = 0.01, velocity: CGFloat = 1_500) {
        let vector = offset(distance, drift: drift)
        for index in 0..<count {
            let sign: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let end = origin.withOffset(CGVector(dx: vector.dx * sign, dy: vector.dy * sign))
            origin.press(forDuration: duration, thenDragTo: end,
                         withVelocity: XCUIGestureVelocity(rawValue: velocity), thenHoldForDuration: 0)
        }
    }
}
