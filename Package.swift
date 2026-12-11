// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AIUsageBar",
    defaultLocalization: "ko",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AIUsageCore",
            targets: ["AIUsageCore"]
        ),
        .executable(
            name: "AIUsageBar",
            targets: ["AIUsageBar"]
        )
    ],
    targets: [
        .target(
            name: "AIUsageCore",
            path: "Sources/AIUsageCore"
        ),
        .executableTarget(
            name: "AIUsageBar",
            dependencies: ["AIUsageCore"],
            path: "Sources/AIUsageBar"
        ),
        .testTarget(
            name: "AIUsageCoreTests",
            dependencies: ["AIUsageCore"],
            path: "Tests/AIUsageCoreTests"
        )
    ]
)
