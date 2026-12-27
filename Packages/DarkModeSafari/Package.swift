// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DarkModeSafari",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AppFeature", targets: ["AppFeature"]),
        .library(name: "PreferencePersistence", targets: ["PreferencePersistence"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
        .package(url: "https://github.com/pointfreeco/sqlite-data", exact: "1.13.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", exact: "1.19.7"),
        .package(url: "https://github.com/pointfreeco/swift-structured-queries", exact: "0.39.2")
    ],
    targets: [
        .target(name: "PreferencePersistence", dependencies: [
            .product(name: "SQLiteData", package: "sqlite-data"),
            .product(name: "StructuredQueries", package: "swift-structured-queries")
        ], resources: [.process("Resources")]),
        .target(name: "AppFeature", dependencies: [
            "PreferencePersistence",
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ], resources: [.process("Resources")]),
        .testTarget(name: "PreferencePersistenceTests", dependencies: [
            "PreferencePersistence"
        ], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "AppFeatureTests",
            dependencies: [
                "AppFeature",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
            ],
            exclude: ["__Snapshots__"]
        )
    ]
)
