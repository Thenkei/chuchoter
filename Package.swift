// swift-tools-version: 6.0

import Foundation
import PackageDescription

let whisperPackagePath = "Packages/whisper.cpp"
let whisperXCFrameworkPath = "\(whisperPackagePath)/build-apple/whisper.xcframework"
let hasLocalWhisperFramework = FileManager.default.fileExists(atPath: whisperXCFrameworkPath)

var dependencies: [Package.Dependency] = []
var appDependencies: [Target.Dependency] = []

if hasLocalWhisperFramework {
    dependencies.append(.package(path: whisperPackagePath))
    appDependencies.append(.product(name: "whisper", package: "whisper.cpp"))
}

let package = Package(
    name: "chuchoter",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(
            name: "Chuchoter",
            targets: ["ChuchoterApp"]
        ),
    ],
    dependencies: dependencies,
    targets: [
        .executableTarget(
            name: "ChuchoterApp",
            dependencies: appDependencies,
            path: "Sources/ChuchoterApp",
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "ChuchoterAppTests",
            dependencies: ["ChuchoterApp"],
            path: "Tests/ChuchoterAppTests"
        ),
    ]
)
