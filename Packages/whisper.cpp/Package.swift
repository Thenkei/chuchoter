// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "whispercpp",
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
