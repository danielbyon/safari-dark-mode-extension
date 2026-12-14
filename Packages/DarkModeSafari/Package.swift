// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DarkModeSafari",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AppFeature", targets: ["AppFeature"])],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2")
    ],
    targets: [
        .target(name: "AppFeature", dependencies: [
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ]),
        .testTarget(name: "AppFeatureTests", dependencies: [
            "AppFeature",
            .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
        ])
    ]
)
