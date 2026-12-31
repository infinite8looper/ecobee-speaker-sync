// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SpotifyEcobee",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "EcobeeCore"),
        .executableTarget(name: "SpotifyEcobee", dependencies: ["EcobeeCore"]),
        .testTarget(name: "EcobeeCoreTests", dependencies: ["EcobeeCore"]),
    ]
)
