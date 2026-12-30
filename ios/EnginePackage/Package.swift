// swift-tools-version: 6.0
import PackageDescription

// Compile Core and its generated catalogs once for all command-line tools and tests.
let commands = [
    "MazeClassicSeedCatalogGenerator", "MazePerfectCountCatalogGenerator", "MazeOptimalityBenchmark",
    "EngineAudit", "LevelCatalogAudit", "MazeDifficultyBenchmark", "MovePersistenceBenchmark"
]

let package = Package(
    name: "PrismRollEngine",
    platforms: [.macOS(.v13)],
    products: [.library(name: "PrismRoll", targets: ["PrismRoll"])]
        + commands.map { .executable(name: $0, targets: [$0]) },
    dependencies: [.package(path: "../Packages/PrismOptimizer")],
    targets: [
        .target(name: "PrismRoll", dependencies: [.product(name: "CPrismOptimizer", package: "PrismOptimizer")]),
        .testTarget(name: "PrismRollTests", dependencies: ["PrismRoll"], exclude: ["__Snapshots__"])
    ] + commands.map { .executableTarget(name: $0, dependencies: ["PrismRoll"]) }
)
