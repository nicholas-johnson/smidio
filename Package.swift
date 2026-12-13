// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipTool",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ClipToolCore", targets: ["ClipToolCore"]),
        .executable(name: "clip-tool", targets: ["clip-tool"]),
        .executable(name: "clip-tool-mcp", targets: ["clip-tool-mcp"]),
        .executable(name: "ClipToolApp", targets: ["ClipToolApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.1.1"),
    ],
    targets: [
        .target(
            name: "ClipToolCore",
            path: "Sources/ClipToolCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ClipToolSpeech",
            dependencies: [
                "ClipToolCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ],
            path: "Sources/ClipToolSpeech",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Speech")]
        ),
        .executableTarget(
            name: "clip-tool",
            dependencies: [
                "ClipToolCore",
                "ClipToolSpeech",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/ClipToolCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "clip-tool-mcp",
            dependencies: ["ClipToolCore", "ClipToolSpeech"],
            path: "Sources/ClipToolMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "ClipToolApp",
            dependencies: ["ClipToolCore"],
            path: "Sources/ClipToolApp",
            resources: [.process("Resources/AppIcon.png")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolCoreTests",
            dependencies: ["ClipToolCore"],
            path: "Tests/ClipToolCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolAppTests",
            dependencies: ["ClipToolApp", "ClipToolCore"],
            path: "Tests/ClipToolAppTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolCLITests",
            dependencies: ["clip-tool"],
            path: "Tests/ClipToolCLITests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolMCPTests",
            dependencies: ["clip-tool-mcp", "ClipToolCore"],
            path: "Tests/ClipToolMCPTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
