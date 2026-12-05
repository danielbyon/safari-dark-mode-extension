// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "PreferenceContracts",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .executable(name: "PreferenceWriter", targets: ["PreferenceWriter"]),
        .library(name: "BridgeControls", targets: ["BridgeControls"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2")
    ],
    targets: [
        .target(name: "PreferenceStore"),
        .target(name: "PreferenceSyncStudy", dependencies: ["PreferenceStore"]),
        .target(name: "BridgeControls", dependencies: ["PreferenceStore"]),
        .testTarget(name: "BridgeControlsTests", dependencies: ["BridgeControls", "PreferenceStore"]),
        .executableTarget(name: "PreferenceWriter", dependencies: ["PreferenceStore"]),
        .executableTarget(
            name: "PreferenceSyncWriter",
            dependencies: ["PreferenceStore"],
            path: "Tests/PreferenceSyncWriter"
        ),
        .target(name: "NativePreferences", dependencies: [
            "PreferenceStore",
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ]),
        .testTarget(name: "PreferenceStoreTests", dependencies: ["PreferenceStore", "PreferenceWriter"]),
        .testTarget(name: "PreferenceSyncStudyTests", dependencies: [
            "PreferenceSyncStudy", "PreferenceStore", "PreferenceSyncWriter"
        ]),
        .testTarget(name: "NativePreferencesTests", dependencies: [
            "NativePreferences", "PreferenceStore",
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ])
    ]
)
