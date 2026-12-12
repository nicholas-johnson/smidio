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
    ],
    targets: [
        .target(
            name: "SmidioCore",
            path: "Sources/SmidioCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "smidio",
            dependencies: [
                "SmidioCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SmidioCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "smidio-mcp",
            dependencies: ["SmidioCore"],
            path: "Sources/SmidioMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SmidioApp",
            dependencies: ["SmidioCore"],
            path: "Sources/SmidioApp",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmidioCoreTests",
            dependencies: ["SmidioCore"],
            path: "Tests/SmidioCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
