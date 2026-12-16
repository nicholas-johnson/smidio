// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipToolMCP",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "clip-tool-mcp", targets: ["clip-tool-mcp"]),
    ],
    dependencies: [
        .package(path: "../cliptool"),
    ],
    targets: [
        .executableTarget(
            name: "clip-tool-mcp",
            dependencies: [
                .product(name: "ClipToolCore", package: "ClipTool"),
                .product(name: "ClipToolSpeech", package: "ClipTool"),
            ],
            path: "Sources/ClipToolMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolMCPTests",
            dependencies: [
                "clip-tool-mcp",
                .product(name: "ClipToolCore", package: "ClipTool"),
            ],
            path: "Tests/ClipToolMCPTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
