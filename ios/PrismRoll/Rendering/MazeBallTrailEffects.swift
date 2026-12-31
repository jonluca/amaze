import SceneKit
import UIKit

/// A fixed sprite pool follows the rendered route, including turns crossed in
/// one frame. Geometry and textures are prepared before input becomes active.
@MainActor
final class MazeBallTrailEffects {
    static let capacity = 72
    static let maxEmissionsPerFrame = 36

    private struct Particle {
        enum Flight {
            case wake
            case motif(size: Float, angle: Float, spin: Float)
        }

        let node: SCNNode
        let sprite: BallTrailTexture.Sprite
        var flight: Flight = .wake
        var isActive: Bool { age < lifetime }
        var age: Double = 0
        var lifetime: Double = 0
        var origin = SIMD3<Float>.zero
        var velocity = SIMD3<Float>.zero
    }

    private let root = SCNNode()
    private var particles: [Particle] = []
    private var geometries: [SCNGeometry] = []
    private var motion = BallTrailStyle.coral.profile
    private var skinID: String?
    private var cameraOrientation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
    private var nextParticle = 0
    private var sequence = 0
    private var distanceSinceEmission: Float = 0
    private(set) var activeParticleCount = 0

    var hasParticles: Bool { activeParticleCount > 0 }
    var preparationResources: [Any] { geometries }

    init() {
        root.name = "ball-trail"
        root.castsShadow = false
        let cycle: [BallTrailTexture.Sprite] = [.first, .wake, .wake, .second, .wake, .wake]
        particles = (0..<Self.capacity).map { index in
            let node = SCNNode()
            node.name = "ball-trail-particle"
            node.castsShadow = false
            node.isHidden = true
            root.addChildNode(node)
            return Particle(node: node, sprite: cycle[index % cycle.count])
        }
    }

    func setCameraOrientation(_ orientation: simd_quatf) {
        cameraOrientation = orientation
    }

    func setSkin(_ skin: BallSkin) {
        guard skinID != skin.id else { return }
        reset()
        skinID = skin.id
        let style = BallTrailStyle(skin: skin)
        motion = style.profile
        geometries = zip(BallTrailTexture.Sprite.allCases, BallTrailTexture.make(for: style)).map { sprite, texture in
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = texture
            material.writesToDepthBuffer = false
            material.blendMode = .alpha
            let plane = SCNPlane(width: 1, height: 1)
            plane.name = sprite == .wake ? "ball-trail-wake" : "ball-trail-motif"
            plane.materials = [material]
            return plane
        }
        for particle in particles { particle.node.geometry = geometries[particle.sprite.rawValue] }
    }

    func advance(by interval: TimeInterval) {
        guard interval.isFinite, interval > 0, hasParticles else { return }
        let step = min(interval, 1.0 / 15)
        for index in particles.indices where particles[index].isActive {
            particles[index].age += step
            if !particles[index].isActive {
                particles[index].node.isHidden = true
                activeParticleCount -= 1
            } else {
                render(particles[index])
            }
        }
        if !hasParticles { root.removeFromParentNode() }
    }

    func emit(from origin: SIMD2<Float>, segments: [SIMD2<Float>], level: MazeLevel,
              root board: SCNNode, interval: TimeInterval) {
        guard skinID != nil, interval.isFinite, interval > 0 else { return }
        let totalDistance = segments.reduce(Float.zero) { $0 + simd_length($1) }
        guard totalDistance.isFinite, totalDistance > 0.00001 else { return }
        // Coalesced input can traverse an entire board in one frame. Increase
        // spacing for that frame instead of doing unbounded particle work.
        let step = min(interval, 1.0 / 15)
        let spacing = max(motion.spacing, totalDistance / Float(Self.maxEmissionsPerFrame))
        distanceSinceEmission = min(distanceSinceEmission, spacing)
        let center = SIMD2(Float(level.width - 1), Float(level.height - 1)) / 2
        var cursor = origin
        var travelled: Float = 0
        var emitted = 0
        for segment in segments {
            let length = simd_length(segment)
            guard length > 0.00001 else { continue }
            let direction = segment / length
            var offset = spacing - distanceSinceEmission
            while offset <= length, emitted < Self.maxEmissionsPerFrame {
                let point = cursor + direction * offset
                let age = step * Double(1 - (travelled + offset) / totalDistance)
                spawn(at: point, direction: direction, age: max(0, age), center: center)
                emitted += 1
                offset += spacing
            }
            distanceSinceEmission = (distanceSinceEmission + length).truncatingRemainder(dividingBy: spacing)
            travelled += length
            cursor += segment
        }
        if hasParticles, root.parent !== board { board.addChildNode(root) }
    }

    func reset() {
        for index in particles.indices where particles[index].isActive {
            particles[index].node.isHidden = true
            particles[index].lifetime = 0
        }
        root.removeFromParentNode()
        nextParticle = 0
        sequence = 0
        distanceSinceEmission = 0
        activeParticleCount = 0
    }

    private func spawn(at point: SIMD2<Float>, direction: SIMD2<Float>, age: Double, center: SIMD2<Float>) {
        let index = nextParticle
        nextParticle = (nextParticle + 1) % Self.capacity
        sequence = (sequence + 1) % 4096
        var particle = particles[index]
        if !particle.isActive {
            activeParticleCount += 1
            particle.node.isHidden = false
        }
        particle.age = age
        let origin = point - direction * 0.18
        if particle.sprite != .wake {
            // Deterministic low-discrepancy spread, without random allocation.
            let variation = (Float(sequence) * 0.618034).truncatingRemainder(dividingBy: 1)
            let side: Float = sequence.isMultiple(of: 2) ? 1 : -1
            let lateral = SIMD2(-direction.y, direction.x)
            let position = origin + lateral * (side * 0.045) - center
            let drift = lateral * (side * motion.spread) - direction * motion.drift
            particle.origin = SIMD3(position.x, 0.20, position.y)
            particle.velocity = SIMD3(drift.x, motion.rise * (0.8 + variation * 0.4), drift.y)
            particle.lifetime = motion.lifetime * Double(0.90 + variation * 0.20)
            particle.flight = .motif(size: motion.size * (0.85 + variation * 0.30),
                                     angle: variation * .pi * 2, spin: motion.spin * side)
        } else {
            let position = origin - center
            particle.origin = SIMD3(position.x, 0.055, position.y)
            particle.velocity = SIMD3(-direction.x, 0, -direction.y) * 0.035
            particle.lifetime = motion.lifetime * Double(Float(0.68))
            particle.node.simdOrientation = simd_quatf(angle: atan2(direction.x, direction.y), axis: SIMD3(0, 1, 0))
                * simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
        }
        particles[index] = particle
        render(particle)
    }

    private func render(_ particle: Particle) {
        let age = Float(particle.age)
        let progress = min(1, age / Float(particle.lifetime))
        // Decelerating drift keeps the tail close to its corridor. Interleaved
        // floor streaks overlap into a tapered wake; the skin's motifs float
        // above it instead of merging into a cloud that obscures the board.
        let driftTime = (1 - exp(-age * 3)) / 3
        particle.node.simdPosition = particle.origin + particle.velocity * driftTime
        let entrance = min(1, age / 0.035)
        let fadeIn = entrance * entrance * (3 - 2 * entrance)
        switch particle.flight {
        case .wake:
            let taper = 1 - progress * 0.82
            particle.node.simdScale = SIMD3(motion.size * 1.25 * taper,
                                            motion.spacing * 3.8 * (1 - progress * 0.25), 1)
            particle.node.opacity = CGFloat(0.72 * fadeIn * pow(1 - progress, 1.6))
        case let .motif(size, angle, spin):
            let easeOut = 1 - (1 - progress) * (1 - progress)
            let scale = size * (1 + (motion.expansion - 1) * easeOut)
                * (1 - progress * 0.25)
            particle.node.simdScale = SIMD3(repeating: scale)
            particle.node.simdOrientation = cameraOrientation * simd_quatf(
                angle: angle + spin * driftTime, axis: SIMD3(0, 0, 1))
            particle.node.opacity = CGFloat(0.90 * fadeIn * pow(1 - progress, 1.45))
        }
    }
}
