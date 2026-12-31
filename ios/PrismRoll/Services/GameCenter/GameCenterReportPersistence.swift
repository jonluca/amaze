import Foundation

struct GameCenterReportPersistence {
    private let defaults: UserDefaults
    private let key = "game-center-report-ledger-v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> GameCenterReportLedger {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(GameCenterReportLedger.self, from: $0) }
            ?? GameCenterReportLedger()
    }

    func save(_ ledger: GameCenterReportLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: key)
    }
}
