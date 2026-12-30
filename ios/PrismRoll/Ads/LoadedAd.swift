import Foundation

struct LoadedAd<Ad> {
    let ad: Ad
    let loadedAt: Date

    // Google ads expire after an hour; leave a five-minute safety margin.
    func isFresh(at date: Date) -> Bool { (0..<55 * 60).contains(date.timeIntervalSince(loadedAt)) }
}
