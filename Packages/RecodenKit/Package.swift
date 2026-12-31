// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecodenKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RecodenKit", targets: ["RecodenCore", "RecodenEngine", "RecodenUI"]),
        .library(name: "RecodenCore", targets: ["RecodenCore"]),
    ],
    targets: [
        // Models, rules and FFmpeg arguments. No processes and no network.
        .target(name: "RecodenCore"),
        // ffmpeg, ffprobe, Quartz, ImageIO and everything else that talks to the system.
        .target(name: "RecodenEngine", dependencies: ["RecodenCore"]),
        .target(name: "RecodenUI", dependencies: ["RecodenCore", "RecodenEngine"]),
        .testTarget(name: "RecodenCoreTests", dependencies: ["RecodenCore"]),
        .testTarget(name: "RecodenEngineTests", dependencies: ["RecodenEngine"]),
        .testTarget(name: "RecodenUITests", dependencies: ["RecodenUI"]),
    ],
    swiftLanguageModes: [.v6]
)
