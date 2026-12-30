#if canImport(UIKit) && canImport(SceneKit)
import SceneKit
import XCTest
@testable import PrismRoll

@MainActor
final class MazePaintEffectsTests: XCTestCase {
    func testPaintingBurstReusesPreparedGeometryAndBoundsLiveEffects() throws {
        let effects = MazePaintEffects()
        let level = MazeLevel.generate(number: 30, mode: .endless)
        let board = SCNNode()
        let resources = effects.preparationResources.compactMap { $0 as? SCNGeometry }
        let preparedGeometry = Set(resources.map(ObjectIdentifier.init))
        let preparedMaterials = Set(resources.flatMap(\.materials).map(ObjectIdentifier.init))
        var encounteredNodes: Set<ObjectIdentifier> = []
        let cells = level.openCells.sorted()
        for index in 0..<300 {
            effects.splash(at: cells[index % cells.count], level: level, root: board)
            XCTAssertLessThanOrEqual(board.childNodes.count, MazePaintEffects.splashCapacity)
            for root in board.childNodes {
                XCTAssertEqual(root.name, "paint-effect")
                encounteredNodes.insert(ObjectIdentifier(root))
                XCTAssertEqual(root.childNodes.count, 5, "Keep four droplets and a ripple per splash")
                for node in root.childNodes {
                    encounteredNodes.insert(ObjectIdentifier(node))
                    XCTAssertTrue(preparedGeometry.contains(ObjectIdentifier(try XCTUnwrap(node.geometry))),
                                  "Movement created geometry outside the prepared pool")
                    XCTAssertFalse(node.castsShadow, "Tiny effects should not add shadow passes")
                }
            }
        }
        XCTAssertEqual(encounteredNodes.count, MazePaintEffects.splashCapacity * 6,
                       "A burst should reuse the same effect nodes")
        XCTAssertEqual(resources.count, 4)
        XCTAssertEqual(preparedGeometry.count, 4)
        XCTAssertEqual(preparedMaterials.count, 1)
        XCTAssertEqual(Set(effects.preparationResources.compactMap { $0 as? SCNGeometry }.map(ObjectIdentifier.init)), preparedGeometry)
        print("PRISM_EFFECT_POOL splashes=300 meshNodes=40 geometries=\(preparedGeometry.count) materials=\(preparedMaterials.count) hotPathGeometryAllocations=0")
        effects.reset()
    }

    func testRecyclingAnActiveSplashRestartsTheOriginalNodes() throws {
        let effects = MazePaintEffects()
        let level = MazeLevel.generate(number: 1, mode: .endless)
        let board = SCNNode()
        effects.splash(at: level.start, level: level, root: board)
        let first = try XCTUnwrap(board.childNodes.first)
        let next = try XCTUnwrap(level.openCells.first { $0 != level.start })
        for _ in 0..<MazePaintEffects.splashCapacity {
            effects.splash(at: next, level: level, root: board)
        }
        let center = MazeBoardBuilder.position(of: next, in: level)
        XCTAssertTrue(board.childNodes.last === first)
        XCTAssertEqual(first.position.x, center.x)
        XCTAssertEqual(first.position.z, center.z)
        XCTAssertTrue(first.childNodes.allSatisfy(\.hasActions))
    }

    func testResetCancelsDetachedActionsAndReusesPoolOnNewBoardWithNewTint() throws {
        let effects = MazePaintEffects(tint: .systemPink)
        let oldLevel = MazeLevel.generate(number: 1, mode: .endless)
        let oldBoard = SCNNode()
        effects.splash(at: oldLevel.start, level: oldLevel, root: oldBoard)
        let firstSplash = try XCTUnwrap(oldBoard.childNode(withName: "paint-effect", recursively: false))
        let previousRoots = oldBoard.childNodes
        effects.reset()
        XCTAssertTrue(oldBoard.childNodes.isEmpty)
        for root in previousRoots {
            XCTAssertNil(root.parent)
            XCTAssertFalse(root.hasActions)
            for node in root.childNodes { XCTAssertFalse(node.hasActions) }
        }

        let newLevel = MazeLevel.generate(number: 80, mode: .endless)
        let newBoard = SCNNode()
        effects.setTint(.systemCyan)
        effects.splash(at: newLevel.start, level: newLevel, root: newBoard)
        let reused = try XCTUnwrap(newBoard.childNode(withName: "paint-effect", recursively: false))
        XCTAssertTrue(reused === firstSplash)
        XCTAssertTrue(oldBoard.childNodes.isEmpty)
        let center = MazeBoardBuilder.position(of: newLevel.start, in: newLevel)
        XCTAssertEqual(reused.position.x, center.x, accuracy: 0.0001)
        XCTAssertEqual(reused.position.z, center.z, accuracy: 0.0001)
        for node in reused.childNodes {
            XCTAssertEqual(node.geometry?.firstMaterial?.diffuse.contents as? UIColor, .systemCyan)
            XCTAssertEqual(node.geometry?.firstMaterial?.emission.contents as? UIColor, .systemCyan)
        }
        effects.reset()
    }

    func testRendererPreparesInactiveEffectsBeforeTheirFirstUse() {
        let renderer = MazeSceneRenderer()
        XCTAssertTrue((renderer.preparationResources.first as? SCNScene) === renderer.scene)
        let geometries = renderer.preparationResources.compactMap { $0 as? SCNGeometry }
        XCTAssertEqual(geometries.count, 7, "Prepare four splash meshes and three completion coin meshes")
        XCTAssertFalse(renderer.scene.rootNode.childNodes.contains { $0.name == "paint-effect" || $0.name == "completion-coins" })
        renderer.stop()
    }
}
#endif
