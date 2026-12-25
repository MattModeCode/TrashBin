// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TrashBin",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "TrashBinCore"),
        .executableTarget(name: "TrashBin", dependencies: ["TrashBinCore"]),
        .testTarget(name: "TrashBinCoreTests", dependencies: ["TrashBinCore"]),
    ]
)
