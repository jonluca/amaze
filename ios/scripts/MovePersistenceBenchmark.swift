import Foundation

/// Classic swipes with undo, using simulated reward histories. Excludes UI,
/// audio, haptics, asynchronous hint solving and operating-system disk flushes.
package enum MovePersistenceBenchmark {
    package static func main() throws {
        let suite = "PrismRoll.MoveBenchmark.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        defer { defaults.removePersistentDomain(forName: suite) }
        let encoder = JSONEncoder()
        let cachedEncoder = GameSnapshotEncoder()
        let useCache = CommandLine.arguments.contains("--cached")
        print(useCache ? "Cached progress encoding" : "Full snapshot encoding")
        let date = Date(timeIntervalSince1970: 1_788_696_000)
        let daily = DailyChallenge.generate(for: date)
        var progress = ProgressData()
        var completed = 0

        for historySize in [0, 100, 1_000, 5_000, 20_000] {
            while completed < historySize {
                completed += 1
                let level = MazeLevel.generate(number: completed, mode: .endless)
                progress.completeLevel(level)
                if completed.isMultiple(of: 3) { progress.claimAdBonus(level: level) }
                if !level.coinCells.isEmpty {
                    progress.awardCollectedCoins(for: EngineAudit.completedRun(level))
                }
            }
            let level = MazeLevel.generate(number: historySize + 1, mode: .endless)
            var run = MazeRun(level: level)
            guard let forward = run.hintDirection else { preconditionFailure("Missing benchmark opening move") }
            let backward = forward.opposite
            var snapshot = GameSnapshot(
                progress: progress,
                runs: ["endless": run,
                       "challenge": MazeRun(level: .generate(number: 1_000, mode: .challenge)),
                       "timed": MazeRun(level: .generate(number: 1_000, mode: .timed))],
                clocks: ["timed": TimedRunState(remainingSeconds: 47)], mode: .endless,
                dailyRun: MazeRun(level: daily.level), dailyID: daily.id,
                dailyActive: false, themeID: "aurora"
            )
            var samples: [(move: Double, encode: Double, save: Double, total: Double)] = []
            for index in 0..<310 {
                let start = ProcessInfo.processInfo.systemUptime
                precondition(Calendar.current.startOfDay(for: date) == daily.date)
                let path = run.move(index.isMultiple(of: 2) ? forward : backward, recomputeFallbackHint: false, recordUndo: true)
                precondition(!path.isEmpty && !run.isComplete)
                snapshot.progress.awardCollectedCoins(for: run)
                snapshot.runs["endless"] = run
                let moved = ProcessInfo.processInfo.systemUptime
                let data = try useCache ? cachedEncoder.encode(snapshot) : encoder.encode(snapshot)
                let encoded = ProcessInfo.processInfo.systemUptime
                defaults.set(data, forKey: "prism.snapshot.v2")
                let saved = ProcessInfo.processInfo.systemUptime
                if index >= 10 { samples.append((moved - start, encoded - moved, saved - encoded, saved - start)) }
            }
            guard let data = defaults.data(forKey: "prism.snapshot.v2") else { throw CocoaError(.fileReadNoSuchFile) }
            let restored = try JSONDecoder().decode(GameSnapshot.self, from: data)
            precondition(restored == snapshot)
            print("History \(historySize), board \(level.number), \(level.openCells.count) cells, \(data.count) JSON bytes; 300 measured moves after 10 warmups")
            for (name, durations) in [("move", samples.map(\.move)), ("encode", samples.map(\.encode)),
                                      ("defaults", samples.map(\.save)), ("total", samples.map(\.total))] {
                let values = durations.map { $0 * 1_000 }.sorted()
                print(String(format: "  %@ median=%.3f p95=%.3f max=%.3f ms", name, values[150], values[284], values[299]))
            }
        }
    }
}
