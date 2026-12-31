/// The product ID suffix fixes its currency amount. Prices come from StoreKit.
enum CoinPack: Int, CaseIterable, Identifiable, Sendable {
    case small = 1_000, medium = 5_500, large = 15_000

    var id: String { "com.jonluca.prismroll.coins.\(coins)" }
    var coins: Int { rawValue }

    static let catalog = allCases
    static let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
}
