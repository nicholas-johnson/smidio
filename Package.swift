// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Smidio",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SmidioCore", targets: ["SmidioCore"]),
        .executable(name: "smidio", targets: ["smidio"]),
        .executable(name: "smidio-mcp", targets: ["smidio-mcp"]),
        .executable(name: "SmidioApp", targets: ["SmidioApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.1.1"),
    ],
    targets: [
        .target(
            name: "SmidioCore",
            path: "Sources/SmidioCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SmidioSpeech",
            dependencies: [
                "SmidioCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ],
            path: "Sources/SmidioSpeech",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Speech")]
        ),
        .executableTarget(
            name: "smidio",
            dependencies: [
                "SmidioCore",
                "SmidioSpeech",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SmidioCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "smidio-mcp",
            dependencies: ["SmidioCore", "SmidioSpeech"],
            path: "Sources/SmidioMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SmidioApp",
            dependencies: ["SmidioCore"],
            path: "Sources/SmidioApp",
            resources: [.process("Resources/AppIcon.png")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmidioCoreTests",
            dependencies: ["SmidioCore"],
            path: "Tests/SmidioCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmidioAppTests",
            dependencies: ["SmidioApp", "SmidioCore"],
            path: "Tests/SmidioAppTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmidioCLITests",
            dependencies: ["smidio"],
            path: "Tests/SmidioCLITests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmidioMCPTests",
            dependencies: ["smidio-mcp", "SmidioCore"],
            path: "Tests/SmidioMCPTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
