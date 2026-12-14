// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PitchLab",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PitchLab", targets: ["PitchLabApp"]),
        .executable(name: "PitchLabCli", targets: ["PitchLabCli"]),
        .library(name: "PitchLabCore", targets: ["PitchLabCore"])
    ],
    targets: [
        .target(
            name: "PitchLabCore",
            dependencies: ["CSQLite"],
            path: "Sources/PitchLabCore"
        ),
        .systemLibrary(name: "CSQLite"),
        .executableTarget(
            name: "PitchLabApp",
            dependencies: ["PitchLabCore"],
            path: "Sources/PitchLabApp"
        ),
        .executableTarget(
            name: "PitchLabCli",
            dependencies: ["PitchLabCore"],
            path: "Sources/PitchLabCli"
        ),
        .testTarget(
            name: "PitchLabCoreTests",
            dependencies: ["PitchLabCore"],
            path: "Tests/PitchLabCoreTests"
        )
    ]
)
