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
            name: "LauncherCore",
            path: "Sources/LauncherCore"
        ),
        .target(
            name: "clAIppyCore",
            dependencies: ["LauncherCore"],
            path: "Sources/clAIppyCore"
        ),
        .target(
            name: "UtilitiesKit",
            dependencies: ["LauncherCore"],
            path: "Sources/UtilitiesKit"
        ),
        .target(
            name: "CaptureKit",
            dependencies: ["LauncherCore"],
            path: "Sources/CaptureKit"
        ),
        .target(
            name: "MemoryKit",
            dependencies: ["LauncherCore", "CaptureKit"],
            path: "Sources/MemoryKit",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "clAIppy",
            dependencies: ["LauncherCore", "clAIppyCore", "UtilitiesKit", "CaptureKit", "MemoryKit"],
            path: "Sources/clAIppy"
        ),
        .testTarget(
            name: "clAIppyTests",
            dependencies: ["clAIppyCore"],
            path: "Tests/clAIppyTests"
        ),
        .testTarget(
            name: "LauncherTests",
            dependencies: ["LauncherCore", "UtilitiesKit", "clAIppyCore"],
            path: "Tests/LauncherTests"
        ),
        .testTarget(
            name: "CaptureTests",
            dependencies: ["CaptureKit", "LauncherCore"],
            path: "Tests/CaptureTests"
        ),
        .testTarget(
            name: "MemoryTests",
            dependencies: ["MemoryKit", "CaptureKit", "clAIppyCore", "LauncherCore"],
            path: "Tests/MemoryTests"
        )
    ]
)
