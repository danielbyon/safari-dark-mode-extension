// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "StoreKitAccess",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "StoreKitAccess", targets: ["StoreKitAccess"])
    ],
    targets: [
        .target(name: "StoreKitAccess"),
        .testTarget(
            name: "StoreKitAccessTests",
            dependencies: ["StoreKitAccess"],
            resources: [.copy("Resources/StoreKitConfiguration.storekit")],
            linkerSettings: [.linkedFramework("StoreKitTest", .when(platforms: [.macOS]))]
        )
    ]
)
