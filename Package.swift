// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Inkover",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "InkoverCore"),
        .executableTarget(name: "Inkover", dependencies: ["InkoverCore"]),
        .testTarget(name: "InkoverTests", dependencies: ["Inkover", "InkoverCore"]),
    ]
)
