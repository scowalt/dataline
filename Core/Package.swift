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
        .library(name: "DatalineSharing", targets: ["DatalineSharing"]),
    ],
    targets: [
        .target(name: "DatalineCore", swiftSettings: approachableConcurrency),
        .target(name: "DatalineSharing", dependencies: ["DatalineCore"], swiftSettings: approachableConcurrency),
        .testTarget(
            name: "DatalineCoreTests",
            dependencies: ["DatalineCore"],
            swiftSettings: approachableConcurrency
        ),
        .testTarget(
            name: "DatalineSharingTests",
            dependencies: ["DatalineCore", "DatalineSharing"],
            swiftSettings: approachableConcurrency
        ),
    ]
)
