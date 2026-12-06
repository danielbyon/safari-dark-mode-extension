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
            exclude: ["StoreKitSessionTests.swift", "Resources"]
        )
    ]
)
