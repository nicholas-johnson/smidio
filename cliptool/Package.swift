// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipTool",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "clip-tool-voiceover", targets: ["clip-tool-voiceover"]),
        .executable(name: "clip-captions-tool", targets: ["clip-captions-tool"]),
        .library(name: "ClipToolCore", targets: ["ClipToolCore"]),
        .library(name: "ClipToolSpeech", targets: ["ClipToolSpeech"]),
        .executable(name: "clip-tool", targets: ["clip-tool"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.1.1"),
    ],
    targets: [
        .executableTarget(
            name: "clip-tool-voiceover",
            dependencies: ["ClipToolCore", .product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: "Sources/ClipVoiceover"
        ),
        .testTarget(name: "VoiceoverTests", dependencies: ["clip-tool-voiceover"]),
        .executableTarget(name: "clip-captions-tool", dependencies: ["ClipToolCore", "ClipToolSpeech"], path: "Sources/ClipCaptions", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CaptionTests", dependencies: ["clip-captions-tool"], swiftSettings: [.swiftLanguageMode(.v5)]),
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
        .testTarget(
            name: "ClipToolCoreTests",
            dependencies: ["ClipToolCore"],
            path: "Tests/ClipToolCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolCLITests",
            dependencies: ["clip-tool"],
            path: "Tests/ClipToolCLITests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
