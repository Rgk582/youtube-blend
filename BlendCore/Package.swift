// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BlendCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "BlendCore", targets: ["BlendCore"])],
    targets: [
        .target(name: "BlendCore"),
        .testTarget(name: "BlendCoreTests", dependencies: ["BlendCore"]),
    ]
)
