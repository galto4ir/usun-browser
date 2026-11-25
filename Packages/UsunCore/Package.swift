// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UsunCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UsunCore", targets: ["UsunCore"]),
    ],
    targets: [
        .target(name: "UsunCore"),
        .testTarget(name: "UsunCoreTests", dependencies: ["UsunCore"]),
    ]
)
