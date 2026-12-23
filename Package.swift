// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AIStatsBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AIStatsBarCore",
            targets: ["AIStatsBarCore"]
        ),
        .executable(
            name: "AIStatsBarApp",
            targets: ["AIStatsBarApp"]
        ),
        .executable(
            name: "aistatsbar-cli",
            targets: ["AIStatsBarCLI"]
        )
    ],
    targets: [
        .target(
            name: "AIStatsBarCore",
            path: "Sources/AIStatsBarCore",
            resources: [
                .copy("Resources/catalog.json")
            ]
        ),
        .executableTarget(
            name: "AIStatsBarApp",
            dependencies: ["AIStatsBarCore"],
            path: "Sources/AIStatsBarApp",
            resources: [
                .copy("Resources/Icons"),
                .copy("Resources/PrivacyInfo.xcprivacy")
            ]
        ),
        .executableTarget(
            name: "AIStatsBarCLI",
            dependencies: ["AIStatsBarCore"],
            path: "Sources/AIStatsBarCLI"
        ),
        .testTarget(
            name: "AIStatsBarCoreTests",
            dependencies: ["AIStatsBarCore"],
            path: "Tests/AIStatsBarCoreTests"
        )
    ]
)
