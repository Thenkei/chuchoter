// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "whisper.cpp",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "whisper",
            targets: ["whisper"]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "whisper",
            path: "build-apple/whisper.xcframework"
        ),
    ]
)
