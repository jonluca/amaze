import UIKit

@MainActor
final class GameplaySwipeHostView: UIView {
    let swipeRecognizer = GameplaySwipeGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        swipeRecognizer.gameplayHost = self
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard swipeRecognizer.view !== window else { return }
        swipeRecognizer.view?.removeGestureRecognizer(swipeRecognizer)
        window?.addGestureRecognizer(swipeRecognizer)
    }

    func detach() {
        swipeRecognizer.view?.removeGestureRecognizer(swipeRecognizer)
        swipeRecognizer.isEnabled = false
        swipeRecognizer.onSwipe = { _, _ in }
    }
}
