// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stash",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Stash", targets: ["Stash"]),
        .library(name: "StashCore", targets: ["StashCore"]),
    ],
    targets: [
        .target(name: "StashCore"),
        .executableTarget(
            name: "Stash",
            dependencies: ["StashCore"]
        ),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"]),
    ]
)
