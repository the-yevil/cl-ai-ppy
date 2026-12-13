// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "clAIppy",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "clAIppy",
            targets: ["clAIppy"]
        )
    ],
    targets: [
        .target(
            name: "clAIppyCore",
            path: "Sources/clAIppyCore"
        ),
        .executableTarget(
            name: "clAIppy",
            dependencies: ["clAIppyCore"],
            path: "Sources/clAIppy"
        ),
        .testTarget(
            name: "clAIppyTests",
            dependencies: ["clAIppyCore"],
            path: "Tests/clAIppyTests"
        )
    ]
)
