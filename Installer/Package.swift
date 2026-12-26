// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Installer",
    platforms: [
        .macOS(.v12),
    ],
    products: [
        .library(name: "DatalineInstaller", targets: ["DatalineInstaller"]),
    ],
    targets: [
        .target(name: "DatalineInstaller", swiftSettings: approachableConcurrency),
        .testTarget(
            name: "DatalineInstallerTests",
            dependencies: ["DatalineInstaller"],
            swiftSettings: approachableConcurrency
        ),
    ]
)
