import XCTest
@testable import PrismRoll

extension XCTestCase {
    func makeGameDefaults() throws -> UserDefaults {
        let suite = "PrismRoll.\(type(of: self)).\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }
}

#if canImport(UIKit)
@MainActor
extension XCTestCase {
    @MainActor
    final class GameClock {
        var elapsed: TimeInterval

        init(_ elapsed: TimeInterval = 0) { self.elapsed = elapsed }
        func now() -> TimeInterval { elapsed }

        func tick(_ store: GameStore, after seconds: TimeInterval) {
            elapsed += seconds
            store.tick()
        }
    }

    enum GamePause: CaseIterable {
        case modal, inactive, hidden, reward, loading

        @MainActor
        func set(_ paused: Bool, on store: GameStore) {
            switch self {
            case .modal: store.setActivity(modal: paused)
            case .inactive: store.setActivity(active: !paused)
            case .hidden: store.setActivity(visible: !paused)
            case .reward: paused ? store.beginReward() : store.finishReward()
            case .loading: store.setPresentationReady(!paused, for: store.runID)
            }
        }
    }

    func makeGameStore() throws -> GameStore { makeGameStore(try makeGameDefaults()) }
    func makeDatedStore() throws -> GameStore { makeDatedStore(try makeGameDefaults()) }

    func makeDatedStore(_ defaults: UserDefaults, uptime: @escaping () -> TimeInterval = { 0 }) -> GameStore {
        makeGameStore(defaults, now: { Date(timeIntervalSince1970: 1_788_696_000) }, uptime: uptime)
    }

    func makeGameStore(_ defaults: UserDefaults, now: @escaping () -> Date = Date.init,
                       uptime: @escaping () -> TimeInterval = { 0 }) -> GameStore {
        let store = GameStore(defaults: defaults, now: now, uptime: uptime)
        store.setHaptics(false)
        store.setSound(false)
        return store
    }

    func savedSnapshot(_ defaults: UserDefaults, file: StaticString = #filePath, line: UInt = #line) throws -> GameSnapshot {
        let data = try XCTUnwrap(defaults.data(forKey: "prism.snapshot.v2"), file: file, line: line)
        return try JSONDecoder().decode(GameSnapshot.self, from: data)
    }

    func savedRun(_ level: MazeLevel, painted: Set<GridCell>, moves: Int) throws -> MazeRun {
        struct SavedRun: Encodable {
            let level: MazeLevel
            let position: GridCell
            let painted: Set<GridCell>
            let moves: Int
            let hintRoute: [MoveDirection] = []
        }
        let saved = SavedRun(level: level, position: level.start, painted: painted, moves: moves)
        return try JSONDecoder().decode(MazeRun.self, from: JSONEncoder().encode(saved))
    }

    func assertRound(_ store: GameStore, run: MazeRun, session: TimeRushSession?, clock: TimedRunState?,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(store.run, run, file: file, line: line)
        XCTAssertEqual(store.timeRushSession, session, file: file, line: line)
        XCTAssertEqual(store.clock, clock, file: file, line: line)
    }

    func playSolution(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) {
        for direction in store.run.level.solution { store.move(direction) }
        XCTAssertTrue(store.run.isComplete, file: file, line: line)
    }

    func playThroughLevel(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) {
        let count = store.isTimeRush ? store.timeRushMazeCount : 1
        playSolution(store, file: file, line: line)
        for _ in 1..<count {
            XCTAssertFalse(store.hasEnded, file: file, line: line)
            XCTAssertTrue(store.advanceTimeRushMaze(after: store.runID), file: file, line: line)
            playSolution(store, file: file, line: line)
        }
        XCTAssertTrue(store.hasEnded, file: file, line: line)
    }

    @discardableResult
    func exhaustMoves(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) throws -> MoveDirection {
        let forward = try XCTUnwrap(store.run.hintDirection, file: file, line: line)
        for index in 0..<100 where !store.hasEnded {
            store.move(index.isMultiple(of: 2) ? forward : forward.opposite)
        }
        XCTAssertTrue(store.isFailed, file: file, line: line)
        return forward
    }

    func blockedDirection(in store: GameStore, file: StaticString = #filePath, line: UInt = #line) throws -> MoveDirection {
        try XCTUnwrap(MoveDirection.allCases.first {
            MazeSolver.path(from: store.run.position, direction: $0, in: store.run.level.openCells).isEmpty
        }, file: file, line: line)
    }

    func completeMaze(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) throws {
        for _ in 0..<500 {
            if store.run.isComplete { return }
            store.move(try XCTUnwrap(store.run.hintDirection, file: file, line: line))
        }
        XCTAssertTrue(store.run.isComplete, "The maze did not complete within 500 hints", file: file, line: line)
    }
}
#endif
