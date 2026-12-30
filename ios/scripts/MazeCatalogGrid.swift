/// The persisted grid uses a fixed 16-column stride, independent of board width.
struct MazeCatalogGrid: Codable, Hashable, Sendable {
    static let levelCount = 1_000
    static let catalog = "Classic / endless / levels 1...1000"
    static let coordinateEncoding = "row * 16 + column"

    let width: Int
    let height: Int
    let startIndex: Int
    let openCells: [Int]

    init(_ level: MazeLevel) {
        width = level.width
        height = level.height
        startIndex = level.start.maskIndex
        openCells = level.openCells.map(\.maskIndex).sorted()
    }

    var shape: [Int] { [width, height] + openCells }
}
