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

    func playSolution(_ store: GameStore, file: StaticString = #filePath, line: UInt = #line) {
        for direction in store.run.level.solution { store.move(direction) }
        XCTAssertTrue(store.run.isComplete, file: file, line: line)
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
