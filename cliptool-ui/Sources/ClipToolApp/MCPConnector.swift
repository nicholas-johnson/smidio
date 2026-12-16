import Foundation
import ClipToolCore

/// Builds `clip-tool-mcp` from the CliptoolMCP package beside this one, then asks `ClientConnect` to write the client's config.
enum MCPConnector {
    static func connect(_ client: AssistantClient) async throws -> URL {
        let launch = try await resolveLaunch()
        return try ClientConnect.install(
            launch: launch,
            for: client,
            home: FileManager.default.homeDirectoryForCurrentUser
        )
    }

    static func installedClients() -> Set<AssistantClient> {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Set(AssistantClient.allCases.filter { ClientConnect.isInstalled($0, home: home) })
    }

    private static func resolveLaunch() async throws -> MCPLaunch {
        if let root = packageRoot(), let swift = findSwift(), let mcp = mcpPackage(near: root) {
            try await buildServer(swift: swift, root: mcp)
            let binary = mcp.appendingPathComponent(".build/debug/clip-tool-mcp")
            if FileManager.default.isExecutableFile(atPath: binary.path) {
                return MCPLaunch(command: binary.path, args: [])
            }
            return MCPLaunch(
                command: swift.path,
                args: ["run", "--package-path", mcp.path, "clip-tool-mcp"]
            )
        }
        if let sibling = siblingBinary() {
            return MCPLaunch(command: sibling.path, args: [])
        }
        throw ClipToolError.io("Clip Tool can't find CliptoolMCP. Open the app from the cliptool-ui package, next to cliptool-mcp.")
    }

    private static func buildServer(swift: URL, root: URL) async throws {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-mcp-build-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: logURL) }
        let handle = try FileHandle(forWritingTo: logURL)
        let process = Process()
        process.executableURL = swift
        process.arguments = ["build", "--package-path", root.path, "--product", "clip-tool-mcp"]
        process.currentDirectoryURL = root
        process.standardOutput = handle
        process.standardError = handle
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
        try handle.close()
        guard status == 0 else {
            let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            let tail = log.split(whereSeparator: \.isNewline).suffix(4).joined(separator: " ")
            let detail = tail.isEmpty ? "The build failed." : String(tail)
            throw ClipToolError.io("The assistant connection didn't build. \(detail)")
        }
    }

    private static func siblingBinary() -> URL? {
        let candidates = [
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("clip-tool-mcp"),
            CommandLine.arguments.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("clip-tool-mcp") },
        ]
        for case let url? in candidates where FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        return nil
    }

    /// `cliptool-mcp` sits next to the UI package.
    private static func mcpPackage(near uiPackage: URL) -> URL? {
        let sibling = uiPackage.deletingLastPathComponent().appendingPathComponent("cliptool-mcp")
        let manifest = sibling.appendingPathComponent("Package.swift")
        guard FileManager.default.fileExists(atPath: manifest.path) else { return nil }
        return sibling
    }

    private static func packageRoot() -> URL? {
        var starts: [URL] = []
        if let exe = Bundle.main.executableURL { starts.append(exe) }
        if let arg = CommandLine.arguments.first { starts.append(URL(fileURLWithPath: arg)) }
        starts.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
        for start in starts {
            var url = start
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                url.deleteLastPathComponent()
            }
            for _ in 0..<8 {
                let manifest = url.appendingPathComponent("Package.swift")
                if FileManager.default.fileExists(atPath: manifest.path) {
                    return url
                }
                let parent = url.deletingLastPathComponent()
                if parent.path == url.path { break }
                url = parent
            }
        }
        return nil
    }

    private static func findSwift() -> URL? {
        for path in ["/usr/bin/swift", "/opt/homebrew/bin/swift"]
            where FileManager.default.isExecutableFile(atPath: path)
        {
            return URL(fileURLWithPath: path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["--find", "swift"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
