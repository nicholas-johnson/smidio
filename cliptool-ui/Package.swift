// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipToolUI",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ClipToolApp", targets: ["ClipToolApp"]),
    ],
    dependencies: [
        .package(path: "../cliptool"),
    ],
    targets: [
        .executableTarget(
            name: "ClipToolApp",
            dependencies: [
                .product(name: "ClipToolCore", package: "ClipTool"),
            ],
            path: "Sources/ClipToolApp",
            resources: [.process("Resources/AppIcon.png")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipToolAppTests",
            dependencies: [
                "ClipToolApp",
                .product(name: "ClipToolCore", package: "ClipTool"),
            ],
            path: "Tests/ClipToolAppTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
