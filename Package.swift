// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "EcobeeSpeakerSync",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "EcobeeCore"),
        .executableTarget(name: "EcobeeSpeakerSync", dependencies: ["EcobeeCore"]),
        .testTarget(name: "EcobeeCoreTests", dependencies: ["EcobeeCore"]),
    ]
)
