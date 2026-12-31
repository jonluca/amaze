import Foundation

/// Exactly one request, cached ad or retry deadline per format.
enum AdInventory<Ad> {
    case empty
    case loading(Task<Void, Never>)
    case ready(Ad, loadedAt: Date)
    case failed(at: Date)

    func ad(at date: Date) -> Ad? {
        // Google ads expire after an hour. Allow a five-minute safety margin.
        guard case let .ready(ad, loadedAt) = self,
              (0..<55 * 60).contains(date.timeIntervalSince(loadedAt)) else { return nil }
        return ad
    }

    func canLoad(at date: Date) -> Bool {
        switch self {
        case .empty: true
        case .loading: false
        case .ready: ad(at: date) == nil
        case .failed(let failure): date.timeIntervalSince(failure) >= AdConfiguration.retryDelay
        }
    }

    mutating func invalidate() {
        if case .failed = self { return }
        if case .loading(let task) = self { task.cancel() }
        self = .empty
    }
}
