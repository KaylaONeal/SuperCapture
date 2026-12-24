// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SuperCaptureCore",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SuperCaptureCore",
            targets: ["SuperCaptureCore"]
        )
    ],
    targets: [
        .target(
            name: "SuperCaptureCore",
            path: "Sources/SuperCaptureCore"
        ),
        .testTarget(
            name: "SuperCaptureCoreTests",
            dependencies: ["SuperCaptureCore"],
            path: "Tests/SuperCaptureCoreTests"
        )
    ]
)
