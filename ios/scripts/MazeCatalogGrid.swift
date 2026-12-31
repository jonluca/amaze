import Foundation

/// Both Classic catalogs persist coordinates with a fixed 16-column stride.
struct MazeCatalogGrid: Codable, Hashable, Sendable {
    static let levelCount = 1_000
    static let ios = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent()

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

    struct CatalogError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    struct Artifact<Entry: Codable>: Codable {
        var schemaVersion = 1
        var catalog = "Classic / endless / levels 1...1000"
        var coordinateEncoding = "row * 16 + column"
        let proofMethod: String?
        let entries: [Entry]

        func encoded() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self)
        }

        static func loadProofs(from url: URL) throws -> [Entry] {
            let saved = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            let current = Self(proofMethod: nil, entries: [])
            guard saved.schemaVersion == current.schemaVersion, saved.catalog == current.catalog,
                  saved.coordinateEncoding == current.coordinateEncoding, saved.proofMethod != nil else {
                throw CatalogError("Unsupported saved proof schema")
            }
            return saved.entries
        }
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func progress(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
