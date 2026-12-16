// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Explainer", platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../cliptool")],
    targets: [
        .target(name: "ExplainerCore", dependencies: [.product(name: "ClipToolCore", package: "cliptool")]),
        .executableTarget(name: "explainer-tool", dependencies: ["ExplainerCore"]),
        .executableTarget(name: "explainer-tool-mcp", dependencies: ["ExplainerCore"]),
        .testTarget(name: "ExplainerTests", dependencies: ["ExplainerCore"])
    ], swiftLanguageModes: [.v5]
)
