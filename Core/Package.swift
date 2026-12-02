// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Core",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "DatalineCore", targets: ["DatalineCore"]),
    ],
    targets: [
        .target(name: "DatalineCore", swiftSettings: approachableConcurrency),
        .testTarget(
            name: "DatalineCoreTests",
            dependencies: ["DatalineCore"],
            swiftSettings: approachableConcurrency
        ),
    ]
)
