// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Dataline",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "Dataline", targets: ["Dataline"]),
        .library(name: "DatalineKit", targets: ["DatalineKit"]),
        .library(name: "DatalineUI", targets: ["DatalineUI"]),
    ],
    dependencies: [
        .package(path: "Core"),
    ],
    targets: [
        .target(
            name: "DatalineKit",
            dependencies: [
                .product(name: "DatalineCore", package: "Core"),
                .product(name: "DatalineSharing", package: "Core", condition: .when(platforms: [.macOS])),
            ],
            swiftSettings: approachableConcurrency
        ),
        .target(
            name: "DatalineUI",
            dependencies: [
                "DatalineKit",
                .product(name: "DatalineCore", package: "Core"),
                .product(name: "DatalineSharing", package: "Core", condition: .when(platforms: [.macOS])),
            ],
            swiftSettings: approachableConcurrency + [.defaultIsolation(MainActor.self)]
        ),
        .target(
            name: "Dataline",
            dependencies: ["DatalineUI"],
            swiftSettings: approachableConcurrency + [.defaultIsolation(MainActor.self)]
        ),
    ]
)
