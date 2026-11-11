// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vertigo",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Vertigo"),
        .testTarget(name: "VertigoTests", dependencies: ["Vertigo"]),
    ]
)
