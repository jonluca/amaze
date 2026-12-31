import Combine
import SceneKit
import UIKit

@MainActor
final class MazeSceneCoordinator: NSObject {
    let renderer = MazeSceneRenderer()
    var onSwipe: (MoveDirection) -> Void
    var onReady: (Bool) -> Void = { _ in }
    var onResultReady: () -> Void = {}
    private enum Phase: Equatable {
        case waiting, preparing, firstFrame(MazeFirstFrameObserver), revealing, ready, stopped
    }

    private struct Readiness: Equatable {
        let run: UUID?
        let revision: Int
        let ready: Bool
    }

    private struct ResultID: Equatable {
        let run: UUID?
        let moves: Int
    }

    private var phase = Phase.waiting
    var isReady: Bool { phase == .ready }
    private weak var canvasView: MazeCanvasView?
    private var moveSubscription: AnyCancellable?
    private var transitionSubscription: AnyCancellable?
    private var transitionFromRunID: UUID?
    private var subscribedRunID: UUID?
    private var displayLink: CADisplayLink?
    private var frameClock = MazeFrameClock()
    private var isActive = true
    private var publishedReadiness: Readiness?
    private var publishedResult: ResultID?
    private var readiness: Readiness { Readiness(run: subscribedRunID, revision: renderer.contentRevision, ready: isReady) }
    private var resultID: ResultID { ResultID(run: subscribedRunID, moves: renderer.acceptedMoveCount) }
    private let haptics: MazeHapticPlayer
    private var completionBeat = MazeCompletionBeat()
    private var receivedMove = false
    private var reduceMotion = false

    init(onSwipe: @escaping (MoveDirection) -> Void, haptics: MazeHapticPlayer? = nil) {
        self.onSwipe = onSwipe
        self.haptics = haptics ?? MazeHapticPlayer()
    }

    func configure(_ view: MazeCanvasView) {
        canvasView = view
        view.setPreparing(true)
        view.sceneView.antialiasingMode = .multisampling4X
        view.sceneView.autoenablesDefaultLighting = false
        view.sceneView.allowsCameraControl = false
        view.sceneView.isPlaying = false
        view.onLayout = { [weak self] size in
            self?.renderer.resize(to: size)
            self?.prepareSceneIfReady()
        }
        view.onVisibilityChange = { [weak self] visible in
            guard let self else { return }
            self.frameClock.reset()
            if !visible { self.canvasView?.finishLevelTransition() }
            if let view = self.canvasView { SceneFrameRatePolicy.apply(to: view.sceneView, displayLink: self.displayLink) }
            self.updatePlayback()
        }
        renderer.onPreparationNeeded = { [weak self] in self?.beginPreparation() }
        renderer.onResourcesReady = { [weak self] in self?.prepareSceneIfReady() }
        let link = CADisplayLink(target: self, selector: #selector(advanceFrame(_:)))
        SceneFrameRatePolicy.apply(to: view.sceneView, displayLink: link)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link
        // Gestures belong to the full gameplay window. The board retains its
        // VoiceOver actions and uses the same readiness gate as that bridge.
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D painting maze"
        view.accessibilityTraits = [.allowsDirectInteraction]
        view.accessibilityCustomActions = MoveDirection.allCases.map { direction in
            UIAccessibilityCustomAction(name: "Roll \(direction.rawValue)") { [weak self] _ in
                guard let self, self.isReady, self.isActive else { return false }
                self.onSwipe(direction)
                return true
            }
        }
    }

    func configureFeedback(enabled: Bool, reduceMotion: Bool) {
        haptics.setEnabled(enabled)
        self.reduceMotion = reduceMotion
        if reduceMotion { canvasView?.finishLevelTransition() }
    }

    func bind(_ events: AnyPublisher<GameMoveEvent, Never>,
              levelTransitions: AnyPublisher<UUID, Never>? = nil, runID: UUID) {
        guard subscribedRunID != runID else { return }
        if transitionFromRunID != subscribedRunID { canvasView?.cancelLevelTransition() }
        transitionFromRunID = nil
        haptics.reset()
        completionBeat = MazeCompletionBeat()
        receivedMove = false
        subscribedRunID = runID
        // This event arrives before the model swaps mazes. Capturing here
        // preserves the outgoing board regardless of SwiftUI update ordering.
        transitionSubscription = levelTransitions?.sink { [weak self] completedRunID in
            guard let self, self.subscribedRunID == completedRunID,
                  self.isReady, self.renderer.resultReady,
                  self.canvasView?.window != nil, !self.reduceMotion else { return }
            self.transitionFromRunID = completedRunID
            self.canvasView?.beginLevelTransition()
        }
        moveSubscription = events.sink { [weak self] event in
            guard let self, self.renderer.receive(event) else { return }
            self.receivedMove = true
            // Reduce Motion snaps the ball without a rolling interval. Preserve
            // move feedback independently of that visual accessibility setting.
            if self.reduceMotion { self.haptics.playStep() }
            self.publishResultIfReady()
        }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        frameClock.reset()
        if !active { canvasView?.finishLevelTransition() }
        updatePlayback()
    }

    func publishResultIfReady() {
        syncHaptics()
        defer { updateDisplayLink() }
        guard renderer.hasResult else { publishedResult = nil; return }
        guard isActive, isReady, renderer.resultReady else { return }
        if receivedMove, renderer.isComplete, completionBeat.begin() {
            renderer.celebrateCompletion()
            haptics.playCompletion()
        }
        let id = resultID
        guard !completionBeat.isPlaying, publishedResult != id else { return }
        // A theme swap invalidates a queued callback, but should never publish a
        // second result for a run that already delivered one.
        DispatchQueue.main.async { [weak self, revision = renderer.contentRevision, onResultReady] in
            guard let self, self.isReady, self.isActive, self.renderer.contentRevision == revision,
                  self.renderer.resultReady, !self.completionBeat.isPlaying,
                  self.resultID == id, self.publishedResult != id else { return }
            self.publishedResult = id
            onResultReady()
        }
    }

    func publishReadiness() {
        let state = readiness
        guard publishedReadiness != state else { return }
        publishedReadiness = state
        // Leave the UIViewRepresentable update transaction before notifying SwiftUI.
        DispatchQueue.main.async { [weak self, onReady] in
            guard let self, self.phase != .stopped, self.readiness == state else { return }
            onReady(state.ready)
        }
    }

    func stop() {
        phase = .stopped
        haptics.stop()
        canvasView?.cancelLevelTransition()
        DispatchQueue.main.async { [onReady] in onReady(false) }
        moveSubscription?.cancel()
        transitionSubscription?.cancel()
        displayLink?.invalidate()
        displayLink = nil
        renderer.onPreparationNeeded = nil
        renderer.onResourcesReady = nil
        renderer.stop()
    }

    private func beginPreparation() {
        phase = .waiting
        syncHaptics()
        publishReadiness()
        frameClock.reset()
        displayLink?.isPaused = true
        canvasView?.sceneView.delegate = nil
        canvasView?.sceneView.isPlaying = false
        canvasView?.sceneView.scene = nil
        canvasView?.setPreparing(true)
    }

    private func prepareSceneIfReady() {
        guard phase == .waiting, renderer.resourcesReady, let view = canvasView,
              view.bounds.width > 0, view.bounds.height > 0 else { return }
        phase = .preparing
        let revision = renderer.contentRevision
        // SceneKit uploads resources and compiles its pipelines on its own
        // background preparation thread, before the scene becomes visible.
        view.sceneView.prepare(renderer.preparationResources) { [weak self, weak view] _ in
            DispatchQueue.main.async {
                guard let self, let view, self.phase == .preparing,
                      self.renderer.contentRevision == revision else { return }
                let observer = MazeFirstFrameObserver { [weak self] in self?.receivedFirstFrame(revision: revision) }
                self.phase = .firstFrame(observer)
                view.sceneView.delegate = observer
                view.sceneView.pointOfView = self.renderer.cameraNode
                view.sceneView.scene = self.renderer.scene
                view.sceneView.isPlaying = self.isActive
            }
        }
    }

    private func receivedFirstFrame(revision: Int) {
        guard case .firstFrame = phase, renderer.contentRevision == revision else { return }
        phase = .revealing
        canvasView?.setPreparing(false)
        canvasView?.sceneView.delegate = nil
        canvasView?.revealLevelTransition(reduceMotion: reduceMotion || !isActive) { [weak self, subscribedRunID] in
            guard let self, self.phase == .revealing, self.renderer.contentRevision == revision,
                  self.subscribedRunID == subscribedRunID else { return }
            self.phase = .ready
            self.frameClock.reset()
            self.publishReadiness()
            self.updatePlayback()
        }
    }

    @objc private func advanceFrame(_ link: CADisplayLink) {
        guard isReady, isActive, canvasView?.window != nil else { return }
        let interval = frameClock.interval(timestamp: link.timestamp, targetTimestamp: link.targetTimestamp)
        completionBeat.advance(by: min(interval, 1.0 / 15))
        renderer.advance(by: interval)
        publishResultIfReady()
    }

    private func syncHaptics() {
        // Warm the engine while the scene prepares, before its first swipe can
        // arrive. Only a ready board with actual motion is allowed to vibrate.
        let active = phase != .stopped && isActive && canvasView?.window != nil
        haptics.setActive(active)
        haptics.setRolling(active && isReady && renderer.pendingMoveCount > 0)
    }

    private func updatePlayback() {
        canvasView?.sceneView.isPlaying = isActive && canvasView?.window != nil && canvasView?.sceneView.scene != nil
        publishResultIfReady()
    }

    private func updateDisplayLink() {
        // SceneKit owns idle coin actions. Only wake the custom clock for motion.
        let playing = isReady && isActive && canvasView?.window != nil && (renderer.needsAdvance || completionBeat.isPlaying)
        guard let displayLink, displayLink.isPaused == playing else { return }
        frameClock.reset()
        displayLink.isPaused = !playing
    }
}
