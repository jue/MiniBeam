// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiniBeam",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "MiniBeamCore",
            targets: ["MiniBeamCore"]
        ),
        .executable(
            name: "MiniBeam",
            targets: ["MiniBeamApp"]
        ),
    ],
    targets: [
        .target(
            name: "MiniBeamCore",
            path: "Sources/MiniBeamCore"
        ),
        .executableTarget(
            name: "MiniBeamApp",
            dependencies: ["MiniBeamCore"],
            path: "Sources/MiniBeamApp"
        ),
        .testTarget(
            name: "MiniBeamCoreTests",
            dependencies: ["MiniBeamCore"],
            path: "Tests/MiniBeamCoreTests"
        ),
    ]
)
