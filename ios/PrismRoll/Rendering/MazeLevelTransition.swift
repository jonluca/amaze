import UIKit

/// Owns the two-board slide without rebuilding the persistent SceneKit view.
@MainActor
final class MazeLevelTransition {
    private enum Phase {
        case preparing(aspectRatio: CGFloat)
        case revealing(UIViewPropertyAnimator, completion: () -> Void)
    }

    private struct Transition {
        let image: UIImageView
        var size: CGSize
        var phase: Phase
    }

    private weak var view: UIView?
    private var transition: Transition?
    var isTransitioning: Bool { transition != nil }

    init(view: UIView) { self.view = view }

    func begin(outgoingImage: UIImage) {
        cancel()
        guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let outgoing = UIImageView(image: outgoingImage)
        outgoing.contentMode = .scaleAspectFit
        outgoing.isUserInteractionEnabled = false
        outgoing.isAccessibilityElement = false
        outgoing.accessibilityElementsHidden = true
        view.clipsToBounds = false
        view.addSubview(outgoing)
        let imageSize = outgoingImage.size
        let aspectRatio = imageSize.width > 0 && imageSize.height > 0
            ? imageSize.height / imageSize.width : view.bounds.height / view.bounds.width
        positionForEntry(outgoing, in: view, aspectRatio: aspectRatio)
        transition = Transition(image: outgoing, size: view.bounds.size, phase: .preparing(aspectRatio: aspectRatio))
    }

    func reveal(reduceMotion: Bool, completion: @escaping () -> Void) {
        guard let transition else { return completion() }
        guard case .preparing = transition.phase else { return }
        guard !reduceMotion, UIView.areAnimationsEnabled else {
            cancel()
            return completion()
        }
        let animator = UIViewPropertyAnimator(duration: 0.30, curve: .easeInOut) { [weak view] in
            view?.transform = .identity
        }
        self.transition?.phase = .revealing(animator, completion: completion)
        animator.addCompletion { [weak self, weak animator] _ in
            guard let self, case let .revealing(current, _) = self.transition?.phase, current === animator else { return }
            self.finish()
        }
        animator.startAnimation()
    }

    func layoutDidChange() {
        guard let transition else { return }
        guard let view else { return cancel() }
        guard view.bounds.size != transition.size else { return }
        // Keep the old board top-anchored during preparation. Once motion starts,
        // settle a resize immediately rather than changing the trajectory.
        guard case let .preparing(aspectRatio) = transition.phase else { return finish() }
        guard view.bounds.width > 0, view.bounds.height > 0 else { return cancel() }
        positionForEntry(transition.image, in: view, aspectRatio: aspectRatio)
        self.transition?.size = view.bounds.size
    }

    func finish() {
        let completion = clear()
        completion?()
    }

    func cancel() { _ = clear() }

    private func clear() -> (() -> Void)? {
        guard let transition else { return nil }
        // Invalidate ownership before stopping UIKit or invoking client code.
        self.transition = nil
        transition.image.removeFromSuperview()
        defer { UIView.performWithoutAnimation { view?.transform = .identity } }
        guard case let .revealing(animator, completion) = transition.phase else { return nil }
        if animator.state == .active { animator.stopAnimation(true) }
        return completion
    }

    private func positionForEntry(_ outgoing: UIImageView, in view: UIView, aspectRatio: CGFloat) {
        // The inverse child translation keeps the old board in its original
        // screen position while the replacement renders below the viewport.
        UIView.performWithoutAnimation {
            view.transform = .identity
            outgoing.transform = .identity
            let height = min(view.bounds.height, view.bounds.width * aspectRatio)
            outgoing.frame = CGRect(origin: view.bounds.origin,
                                    size: CGSize(width: view.bounds.width, height: height))
            view.transform = CGAffineTransform(translationX: 0, y: view.bounds.height)
            outgoing.transform = CGAffineTransform(translationX: 0, y: -view.bounds.height)
        }
    }
}
