import Foundation

/// Keeps the wallet and receipt ledger in one atomic file, independently of
/// frequently changing run snapshots. Owned synchronously by GameStore.
final class ProgressPersistence {
    private let url: URL?
    private let encoder = GameSnapshotEncoder()
    private var cached: ProgressData?
    private var unreadable = false

    init(url: URL?) { self.url = url }

    static func defaultURL(for defaults: UserDefaults) -> URL? {
        guard defaults === UserDefaults.standard else { return nil }
        return URL.applicationSupportDirectory.appending(path: "PrismRoll/progress.json")
    }

    func restore(from defaults: UserDefaults) -> (snapshot: GameSnapshot, needsMigration: Bool) {
#if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("--uitesting")
        if isUITesting {
            for key in ["prism.snapshot.v2", "prism.progress", "prism.runs", "prism.mode"] { defaults.removeObject(forKey: key) }
            resetForUITesting()
        }
#endif
        let decoder = JSONDecoder()
        func read<T: Decodable>(_ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? decoder.decode(T.self, from: $0) }
        }
        let data = defaults.data(forKey: "prism.snapshot.v2")
        let snapshot = data.flatMap { try? decoder.decode(GameSnapshot.self, from: $0) }
        let progress = (try? load()) ?? snapshot?.progress ?? read("prism.progress")
        var state = snapshot ?? GameSnapshot(
            progress: ProgressData(), runs: read("prism.runs") ?? [:],
            clocks: [:], mode: GameMode(rawValue: defaults.string(forKey: "prism.mode") ?? "") ?? .endless,
            dailyRun: nil, dailyID: nil, dailyActive: false, themeID: "aurora"
        )
        if let progress { state.progress = progress }
        let needsMigration = data == nil && (progress != nil || !state.runs.isEmpty)
#if DEBUG
        // Exercise expensive collection purchases without thousands of UI swipes.
        // A wallet fixture is accepted only alongside the destructive test reset.
        func fixture(_ flag: String, in range: ClosedRange<Int>) -> Int? {
            guard isUITesting, let index = arguments.firstIndex(of: flag),
                  arguments.indices.contains(index + 1), let value = Int(arguments[index + 1]),
                  range.contains(value) else { return nil }
            return value
        }
        if let coins = fixture("--ui-test-coins", in: 0...150_000) { state.progress.points = coins }
        if let level = fixture("--ui-test-level", in: 1...1_000) { state.progress.endlessLevel = level }
#endif
        return (state, needsMigration)
    }

    func load() throws -> ProgressData? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let progress = try JSONDecoder().decode(ProgressData.self, from: Data(contentsOf: url))
            cached = progress
            return progress
        } catch {
            unreadable = true
            throw error
        }
    }

    func persist(_ snapshot: GameSnapshot) throws -> Data {
        let data = try encoder.encode(snapshot)
        try persist(snapshot.progress)
        return data
    }

    func persist(_ progress: ProgressData) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        guard cached != progress else { return }
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(progress).write(to: url, options: .atomic)
        }
        cached = progress
    }

    var supportsDurablePurchases: Bool { url != nil && !unreadable }

#if DEBUG
    func resetForUITesting() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
        cached = nil
        unreadable = false
    }
#endif
}
