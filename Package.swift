// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Cotaken",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CotakenCore", targets: ["CotakenCore"]),
        .executable(name: "CotakenApp", targets: ["CotakenApp"])
    ],
    targets: [
        .target(
            name: "CotakenCore",
            dependencies: [],
            path: "Sources/CotakenCore"
        ),
        .executableTarget(
            name: "CotakenApp",
            dependencies: ["CotakenCore"],
            path: "Sources/CotakenApp"
        ),
        .testTarget(
            name: "CotakenCoreTests",
            dependencies: ["CotakenCore"],
            path: "Tests/CotakenCoreTests"
        )
    ]
)
