// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "PreferenceContracts",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .executable(name: "AppearanceSample", targets: ["AppearanceSampleApp"]),
        .executable(name: "PreferenceWriter", targets: ["PreferenceWriter"]),
        .library(name: "BridgeControls", targets: ["BridgeControls"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
.package(url: "https://github.com/BarredEwe/Prefire.git", exact: "6.4.0"),
.package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0")
    ],
    targets: [
        .target(name: "PreferenceStore", resources: [
            .process("Resources/unicode-case-fold-16.json"),
            .process("Resources/unicode-grapheme-16.json"),
            .process("Resources/UNICODE-LICENSE.txt"),
        ]),
        .target(name: "PreferenceSyncStudy", dependencies: ["PreferenceStore"]),
        .target(name: "BridgeControls", dependencies: ["PreferenceStore"]),
        .testTarget(name: "BridgeControlsTests", dependencies: ["BridgeControls", "PreferenceStore"]),
        .executableTarget(name: "PreferenceWriter", dependencies: ["PreferenceStore"]),
        .executableTarget(
            name: "PreferenceSyncWriter",
            dependencies: ["PreferenceStore"],
            path: "Tests/PreferenceSyncWriter"
        ),
        .executableTarget(
            name: "AppearanceSampleApp",
            dependencies: ["NativePreferences"],
path: "Fixtures/AppearanceSampleApp",
exclude: ["README.md"]
        ),
        .target(name: "NativePreferences", dependencies: [
            "PreferenceStore",
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ]),
        .testTarget(name: "PreferenceStoreTests", dependencies: ["PreferenceStore", "PreferenceWriter"], resources: [
            .copy("Fixtures/GraphemeBreakTest-16.txt"),
        ]),
        .testTarget(name: "PreferenceSyncStudyTests", dependencies: [
            "PreferenceSyncStudy", "PreferenceStore", "PreferenceSyncWriter"
        ]),
        .testTarget(
            name: "NativePreferencesTests",
            dependencies: [
                "NativePreferences",
                "PreferenceStore",
                .product(name: "Prefire", package: "Prefire"),
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            exclude: ["__Snapshots__"],
            plugins: [.plugin(name: "PrefireTestsPlugin", package: "Prefire")]
        )
    ]
)
