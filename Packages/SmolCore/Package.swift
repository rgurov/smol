// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SmolCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SmolCore", targets: ["SmolCore"])],
    targets: [
        .target(name: "SmolCore"),
        .testTarget(name: "SmolCoreTests", dependencies: ["SmolCore"]),
    ]
)
