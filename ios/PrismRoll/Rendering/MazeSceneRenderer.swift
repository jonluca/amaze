import SceneKit
import UIKit

@MainActor
final class MazeSceneRenderer {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    var onPreparationNeeded: (() -> Void)?
    var onResourcesReady: (() -> Void)?
    private(set) var resourcesReady = false
    private(set) var contentRevision = 0
    private var board: MazeBoardBuilder.Board?
    private let shadowMaterial = SCNMaterial()
    private let ballRoot = SCNNode()
    private let ballShape = SCNNode()
    private let ball = SCNNode(geometry: SCNSphere(radius: 0.405))
    private let paintEffects = MazePaintEffects()
    private let ballTrail = MazeBallTrailEffects()
    private let completionCoins = MazeCompletionCoinEffects()
    private var ballImpact = MazeBallImpact()
    var preparationResources: [Any] { [scene] + paintEffects.preparationResources + ballTrail.preparationResources + completionCoins.preparationResources }
    private enum Outcome { case playing, complete, failed }
    private struct Target {
        let position: GridCell
        let painted: Set<GridCell>
        var outcome: Outcome
    }

    private var pathMarkers: [GridCell: SCNNode] = [:]
    private var target: Target?
    private var lastResetID: UUID?
    private(set) var acceptedMoveCount = 0
    var pendingMoveCount: Int { motion.pendingMoveCount }
    var needsAdvance: Bool { motion.isMoving || ballTrail.hasParticles || ballImpact.isPlaying || completionCoins.hasParticles }
    var hasResult: Bool { (target?.outcome ?? .playing) != .playing }
    var isComplete: Bool { target?.outcome == .complete }
    var resultReady: Bool { hasResult && !motion.isMoving }
    var renderedCellPosition: SIMD2<Float> { motion.position }
    var renderedPainted: Set<GridCell> { motion.painted }
    var markedUnpaintedCells: Set<GridCell> { Set(pathMarkers.filter { !$0.value.isHidden }.keys) }
    private var skinID: String?
    private var viewportSize = CGSize(width: 360, height: 390)
    private var materialTask: Task<Void, Never>?
    private var motion = MazeMotionTimeline()
    private var reduceMotion = UIAccessibility.isReduceMotionEnabled
    private var differentiateWithoutColor = false

    init() { configureScene() }

    func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0, size != viewportSize else { return }
        viewportSize = size
        frameBoard()
    }

    func setReduceMotion(_ enabled: Bool) {
        guard enabled != reduceMotion else { return }
        reduceMotion = enabled
        // A retained scene must react when the accessibility setting changes,
        // including movement and decorative actions already in flight.
        snap()
    }

    func setDifferentiateWithoutColor(_ enabled: Bool) {
        guard enabled != differentiateWithoutColor else { return }
        differentiateWithoutColor = enabled
        rebuildPathMarkers()
    }

    func update(_ run: MazeRun, skin: BallSkin, timeExpired: Bool = false,
                theme: BoardTheme = .aurora, resetID: UUID) {
        let level = run.level
        let changedLayout = board?.matches(level) != true
        let rebuild = changedLayout || board?.theme != theme
        let newRun = changedLayout || resetID != lastResetID
        let outcome: Outcome = run.isFailed || timeExpired ? .failed : .playing
        if newRun {
            acceptedMoveCount = run.moves
            lastResetID = resetID
            target = Target(position: run.position, painted: run.painted, outcome: run.isComplete ? .complete : outcome)
        } else if run.moves == acceptedMoveCount, !isComplete {
            // Ordered events own movement. Only a matching snapshot can expire or revive the clock.
            target?.outcome = outcome
        }
        let reset = rebuild || newRun
        if rebuild || skinID != skin.id || (reset && !resourcesReady) {
            resourcesReady = false
            contentRevision += 1
            onPreparationNeeded?()
            let tint = BallMaterialFactory.color(hex: MazePaintPalette.hex(for: skin, levelNumber: level.number))
            if rebuild {
                board?.root.removeFromParentNode()
                let built = MazeBoardBuilder.build(level: level, tint: tint, theme: theme)
                board = built
                scene.rootNode.addChildNode(built.root)
                rebuildPathMarkers()
                frameBoard()
            } else if skinID != skin.id {
                board?.paint.materials = [BallMaterialFactory.paintTile(tint)]
            }
            skinID = skin.id
            ballTrail.setSkin(skin)
            paintEffects.setTint(tint)
            prepareMaterials(skin: skin, theme: theme)
        }
        if reset { snap() }
    }

    @discardableResult
    func receive(_ event: GameMoveEvent) -> Bool {
        guard event.runID == lastResetID, event.moves > acceptedMoveCount else { return false }
        let origin = target?.position
        acceptedMoveCount = event.moves
        target = Target(position: event.position, painted: event.painted, outcome: event.isComplete ? .complete : .playing)
        // A missed turn must never cut across a wall.
        if !reduceMotion, let origin, origin == event.start, let board,
           let direction = MoveDirection.allCases.first(where: { origin.neighbor(in: $0) == event.path.first }),
           event.path.last == event.position,
           event.path == MazeSolver.path(from: origin, direction: direction, in: board.level.openCells) {
            motion.enqueue(MazeSceneMove(origin: origin, path: event.path, position: event.position,
                                         painted: event.painted, isComplete: event.isComplete))
        } else {
            snap()
        }
        return true
    }

    func advance(by interval: TimeInterval) {
        guard resourcesReady, needsAdvance, let board, interval.isFinite, interval > 0 else { return }
        let level = board.level
        let step = min(interval, 1.0 / 15)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        ballTrail.advance(by: step)
        let wasDeformed = ballImpact.isPlaying
        ballImpact.advance(by: step)
        completionCoins.advance(by: step)
        let origin = motion.position
        let frame = motion.advance(by: interval)
        if !reduceMotion, let direction = frame.wallImpactDirection {
            ballImpact.begin(direction: direction)
        }
        if wasDeformed || ballImpact.isPlaying {
            let (scale, offset) = ballImpact.deformation
            ballShape.simdScale = scale
            ballShape.simdPosition = SIMD3(0, 0.423, 0) + offset
        }
        if !frame.rotations.isEmpty {
            if !reduceMotion {
                ballTrail.emit(from: origin, segments: frame.rotations, level: level, root: board.root, interval: interval)
            }
            ballRoot.position = SCNVector3(motion.position.x - Float(level.width - 1) / 2, 0,
                                          motion.position.y - Float(level.height - 1) / 2)
        }
        for delta in frame.rotations {
            let distance = simd_length(delta)
            if distance > 0.00001 {
                let turn = simd_quatf(angle: distance / 0.405, axis: SIMD3(delta.y / distance, 0, -delta.x / distance))
                ball.simdOrientation = turn * ball.simdOrientation
            }
        }
        for cell in frame.paintedCells {
            board.paintTiles[cell]?.opacity = 1
            pathMarkers[cell]?.isHidden = true
            if let coin = board.coins[cell], coin.opacity > 0 {
                coin.removeAllActions()
                coin.runAction(.group([.moveBy(x: 0, y: 0.35, z: 0, duration: 0.18), .fadeOut(duration: 0.18)]))
            }
        }
        SCNTransaction.commit()
        // A fast frame may cross several cells; a bounded, prepared splash pool
        // keeps the wet trail without uploading geometry during movement.
        if let cell = frame.paintedCells.last { paintEffects.splash(at: cell, level: level, root: board.root) }
    }

    func celebrateCompletion() {
        guard resultReady, isComplete, let board, let target else { return }
        completionCoins.celebrate(at: target.position, level: board.level, root: board.root, reduceMotion: reduceMotion)
    }

    func stop() {
        materialTask?.cancel()
        contentRevision += 1
        resourcesReady = false
        snap()
    }

    private func snap() {
        guard let target, let board else { return }
        let painted = target.painted
        motion.reset(position: target.position, painted: painted)
        paintEffects.reset()
        ballTrail.reset()
        ballImpact.reset()
        completionCoins.reset()
        ballRoot.removeAllActions()
        ball.removeAllActions()
        ballRoot.position = MazeBoardBuilder.position(of: target.position, in: board.level)
        ballShape.simdScale = SIMD3(repeating: 1)
        ballShape.position = SCNVector3(0, 0.423, 0)
        ball.position = SCNVector3Zero
        ball.eulerAngles = SCNVector3(0.1, 0.4, -0.2)
        for (cell, tile) in board.paintTiles { tile.opacity = painted.contains(cell) ? 1 : 0 }
        for (cell, marker) in pathMarkers { marker.isHidden = painted.contains(cell) }
        for (cell, coin) in board.coins {
            let center = MazeBoardBuilder.position(of: cell, in: board.level)
            coin.position = SCNVector3(center.x, 0.39, center.z)
            coin.scale = SCNVector3(1, 1, 1)
            coin.removeAllActions()
            let collected = painted.contains(cell)
            coin.opacity = collected ? 0 : 1
            if !collected { MazeCoinBuilder.animate(coin, reduceMotion: reduceMotion) }
        }
    }

    private func rebuildPathMarkers() {
        for marker in pathMarkers.values { marker.removeFromParentNode() }
        pathMarkers.removeAll()
        guard differentiateWithoutColor, let board else { return }
        pathMarkers = MazePathMarkerBuilder.make(level: board.level)
        for (cell, marker) in pathMarkers {
            // Queued input can be ahead of the visible ball. A marker disappears
            // only when that cell's paint is actually shown, including live toggles.
            marker.isHidden = motion.painted.contains(cell)
            board.root.addChildNode(marker)
        }
    }

    private func prepareMaterials(skin: BallSkin, theme: BoardTheme) {
        materialTask?.cancel()
        let revision = contentRevision
        materialTask = Task { [weak self] in
            let material = await BallMaterialFactory.make(for: skin)
            let (shadow, timber) = await ProceduralTextures.shared.board(for: theme)
            guard !Task.isCancelled, let self, self.contentRevision == revision else { return }
            self.ball.geometry?.materials = [material]
            self.shadowMaterial.diffuse.contents = shadow
            // Clones share their template's geometry and material.
            let coin = self.board?.coins.values.first?.childNode(withName: "coin-gold", recursively: false)
            coin?.geometry?.firstMaterial?.reflective.contents = material.reflective.contents
            if let timber { self.board?.walls.diffuse.contents = timber }
            self.resourcesReady = true
            self.onResourcesReady?()
        }
    }

    private func configureScene() {
        MazeStudioLighting.configure(scene: scene, cameraNode: cameraNode)
        ballTrail.setCameraOrientation(cameraNode.simdOrientation)
        completionCoins.setCameraOrientation(cameraNode.simdOrientation)
        shadowMaterial.lightingModel = .constant
        shadowMaterial.diffuse.contents = UIColor.clear
        shadowMaterial.writesToDepthBuffer = false
        let contact = SCNNode(geometry: SCNPlane(width: 1.18, height: 1.18))
        contact.geometry?.materials = [shadowMaterial]
        contact.eulerAngles.x = -.pi / 2
        contact.position = SCNVector3(0.03, 0.03, 0.06)
        contact.castsShadow = false
        ballRoot.addChildNode(contact)
        (ball.geometry as? SCNSphere)?.segmentCount = 48
        ballShape.name = "ball-impact"
        ballShape.position.y = 0.423
        ball.castsShadow = true
        ballShape.addChildNode(ball)
        ballRoot.addChildNode(ballShape)
        scene.rootNode.addChildNode(ballRoot)
    }

    private func frameBoard() {
        guard let level = board?.level else { return }
        cameraNode.camera?.orthographicScale = MazeCameraFraming.scale(width: level.width, height: level.height, viewport: viewportSize)
    }
}
