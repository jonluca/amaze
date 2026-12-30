#if canImport(UIKit) && canImport(SceneKit)
import SceneKit
import XCTest
@testable import PrismRoll

@MainActor
extension XCTestCase {
    func animatedRenderer() -> MazeSceneRenderer {
        let renderer = MazeSceneRenderer()
        renderer.setReduceMotion(false)
        renderer.consumesMoveEvents = true
        return renderer
    }

    func prepareRenderer(_ renderer: MazeSceneRenderer, run: MazeRun, runID: UUID,
                         skin: BallSkin = BallSkin.catalog[0]) async {
        renderer.update(level: run.level, position: run.position, painted: run.painted, skin: skin,
                        isComplete: run.isComplete, moveCount: run.moves, resetID: runID)
        // Replaying the same board reuses ready resources without another callback.
        guard !renderer.resourcesReady else { return }
        let ready = expectation(description: "\(skin.name) materials ready")
        renderer.onResourcesReady = { ready.fulfill() }
        defer { renderer.onResourcesReady = nil }
        await fulfillment(of: [ready], timeout: 10)
        XCTAssertTrue(renderer.resourcesReady)
    }

    func renderMove(_ direction: MoveDirection, run: inout MazeRun, renderer: MazeSceneRenderer, runID: UUID,
                    file: StaticString = #filePath, line: UInt = #line) {
        let start = run.position
        let path = run.move(direction)
        XCTAssertFalse(path.isEmpty, file: file, line: line)
        renderer.receive(GameMoveEvent(runID: runID, start: start, path: path, run: run))
    }

    func snapshotter(for renderer: MazeSceneRenderer) async -> SCNRenderer {
        let snapshotter = SCNRenderer(device: nil, options: nil)
        snapshotter.scene = renderer.scene
        snapshotter.pointOfView = renderer.cameraNode
        let prepared = await withCheckedContinuation { continuation in
            snapshotter.prepare(renderer.preparationResources) { success in
                continuation.resume(returning: success)
            }
        }
        XCTAssertTrue(prepared, "SceneKit could not prepare the snapshot")
        return snapshotter
    }
}
#endif
