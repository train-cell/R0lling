// swift-tools-version: 6.3
// The Meta DAT SDK currently requires the Swift 6.3 toolchain. Keep this package in Swift 5 language mode while adopting the compatible manifest/toolchain.

import PackageDescription

let package = Package(
    name: "R0lling",
    defaultLocalization: "el",
    platforms: [
        // PackageDescription has no `.v17_2` case; the DAT 1.1.0 binaries target iOS 17.2 (floor unchanged since DAT 0.9.0).
        .iOS("17.2"),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "R0lling",
            targets: ["R0lling"]
        ),
        .library(
            name: "RollingCaptureKit",
            targets: ["RollingCaptureKit"]
        )
    ],
    dependencies: [
        .package(
            url: "https://github.com/facebook/meta-wearables-dat-ios",
            exact: "1.1.0"
        )
    ],
    targets: [
        .target(
            name: "R0lling",
            dependencies: [
                // P2-T2: R0lling delegates the DAT lifecycle + URL routing to
                // RollingCaptureKit (plan §4 boundary: no direct MWDAT imports
                // in R0lling App code; MetaDATStreamBridge keeps its imports
                // until P3-T1 rewires Glasses).
                "RollingCaptureKit",
                .product(name: "MWDATCore", package: "meta-wearables-dat-ios", condition: .when(platforms: [.iOS])),
                .product(name: "MWDATCamera", package: "meta-wearables-dat-ios", condition: .when(platforms: [.iOS]))
            ],
            path: "Sources/R0lling",
            exclude: ["Experimental/README.md"],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .define("SWIFT_PACKAGE")
            ]
        ),
        .testTarget(
            name: "R0llingTests",
            dependencies: ["R0lling"],
            path: "Tests/R0llingTests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        // P2-T1: capture layer extracted from vision-bridge/ios (pure move + platform guards).
        // DAT products are iOS-conditioned exactly like the R0lling target; macOS builds skip them.
        .target(
            name: "RollingCaptureKit",
            dependencies: [
                .product(name: "MWDATCore", package: "meta-wearables-dat-ios", condition: .when(platforms: [.iOS])),
                .product(name: "MWDATCamera", package: "meta-wearables-dat-ios", condition: .when(platforms: [.iOS]))
            ],
            path: "Sources/RollingCaptureKit",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "RollingCaptureKitTests",
            dependencies: ["RollingCaptureKit"],
            path: "Tests/RollingCaptureKitTests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
