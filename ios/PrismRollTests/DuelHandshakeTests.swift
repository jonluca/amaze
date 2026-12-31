import Foundation
import XCTest
@testable import PrismRoll

final class DuelHandshakeTests: XCTestCase {
    func testLegacyPeerCannotStartADifferentGeneratedMaze() throws {
        let oldHello = Data(#"{"hello":{"version":2}}"#.utf8)
        let message = try JSONDecoder().decode(DuelMessage.self, from: oldHello)
        var handshake = DuelHandshake.waiting
        XCTAssertFalse(handshake.accepts(message))
        XCTAssertEqual(handshake, .rejected)
        XCTAssertFalse(handshake.accepts(.setup(id: "match", seed: 5)))
        XCTAssertFalse(handshake.accepts(.start(id: "match")))
        XCTAssertFalse(handshake.accepts(.hello(version: DuelHandshake.version)),
                       "A rejected connection cannot be revived by a later packet")
    }

    func testSetupAndStartRequireAPriorCompatibleHelloIncludingInvites() {
        for message in [DuelMessage.setup(id: "match", seed: 5), .ready(id: "match"), .start(id: "match")] {
            var handshake = DuelHandshake.waiting
            XCTAssertEqual(handshake, .waiting)
            XCTAssertFalse(handshake.accepts(message))
            XCTAssertEqual(handshake, .rejected)
        }
    }

    func testCompatiblePeersCanExchangeTheWholeRoundProtocol() throws {
        var handshake = DuelHandshake.waiting
        let messages: [DuelMessage] = [
            .hello(version: DuelHandshake.version), .hello(version: DuelHandshake.version),
            .setup(id: "match", seed: 5),
            .ready(id: "match"), .start(id: "match"),
            .progress(id: "match", painted: 10, total: 10, moves: 12),
            .finish(id: "match"), .result(id: "match", winner: "peer")
        ]
        for message in messages {
            let data = try JSONEncoder().encode(message)
            XCTAssertTrue(handshake.accepts(try JSONDecoder().decode(DuelMessage.self, from: data)))
        }
        XCTAssertEqual(handshake, .compatible)
    }

    func testProgressIsBoundedToAnActiveRoundAndKnownBoard() {
        var session = DuelSession(id: "match", seed: 1, localID: "a", opponentID: "b")
        XCTAssertFalse(session.record(.local, painted: 1, total: 4, moves: 0))
        session.phase = .playing
        XCTAssertTrue(session.record(.local, painted: 1, total: 4, moves: 0))
        XCTAssertFalse(session.record(.local, painted: 1, total: 0, moves: 0))
        XCTAssertFalse(session.record(.local, painted: 5, total: 4, moves: 1))
        XCTAssertFalse(session.record(.local, painted: 4, total: 5, moves: 1))
        XCTAssertFalse(session.record(.local, painted: 4, total: 4, moves: -1))
        XCTAssertTrue(session.record(.local, painted: 4, total: 4, moves: 2))
        XCTAssertTrue(session.completed(.local))
        XCTAssertFalse(session.completed(.opponent))
        XCTAssertTrue(session.record(.opponent, painted: 2, total: 4, moves: 1))
        XCTAssertFalse(session.record(.opponent, painted: 1, total: 4, moves: 2))
        XCTAssertFalse(session.record(.opponent, painted: 3, total: 4, moves: 0))
        XCTAssertEqual(session.opponentProgress, 0.5)
        session.phase = .finished(.local)
        XCTAssertFalse(session.record(.local, painted: 4, total: 4, moves: 3))
    }

    func testNewMatchCannotInheritPreviousCompatibility() {
        var handshake = DuelHandshake.waiting
        XCTAssertTrue(handshake.accepts(.hello(version: DuelHandshake.version)))
        handshake = DuelHandshake.waiting
        XCTAssertNotEqual(handshake, .compatible)
        XCTAssertFalse(handshake.accepts(.progress(id: "old", painted: 1, total: 10, moves: 0)))
        handshake = DuelHandshake.waiting
        XCTAssertTrue(handshake.accepts(.hello(version: DuelHandshake.version)))
        XCTAssertFalse(handshake.accepts(.hello(version: DuelHandshake.version + 1)))
        XCTAssertFalse(handshake.accepts(.finish(id: "match")))
    }
}
