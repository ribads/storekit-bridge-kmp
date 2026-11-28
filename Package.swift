// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "StoreKitBridge",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "StoreKitBridge",
            targets: ["StoreKitBridge"]
        ),
    ],
    targets: [
        .target(name: "StoreKitBridge"),
        .testTarget(
            name: "StoreKitBridgeTests",
            dependencies: ["StoreKitBridge"]
        ),
    ]
)
