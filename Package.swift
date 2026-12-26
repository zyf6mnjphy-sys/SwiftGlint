// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftGlint",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SwiftGlintCore", targets: ["SwiftGlintCore"]),
        .executable(name: "SwiftGlint", targets: ["SwiftGlint"])
    ],
    targets: [
        .target(name: "SwiftGlintCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "SwiftGlint", dependencies: ["SwiftGlintCore"]),
        .testTarget(name: "SwiftGlintCoreTests", dependencies: ["SwiftGlintCore"])
    ]
)
