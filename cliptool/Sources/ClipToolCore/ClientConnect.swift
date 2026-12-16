import Foundation

/// A desktop client that can launch `clip-tool-mcp`. Claude and Cursor store JSON. Grok and ChatGPT store TOML.
public enum AssistantClient: String, CaseIterable, Identifiable, Sendable {
    case claude
    case grok
    case chatgpt
    case cursor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claude: "Claude"
        case .grok: "Grok"
        case .chatgpt: "ChatGPT"
        case .cursor: "Cursor"
        }
    }

    var usesJSON: Bool {
        switch self {
        case .claude, .cursor: true
        case .grok, .chatgpt: false
        }
    }
}

/// The executable and arguments a client uses to start the Clip Tool MCP server.
public struct MCPLaunch: Equatable, Sendable {
    public var command: String
    public var args: [String]

    public init(command: String, args: [String]) {
        self.command = command
        self.args = args
    }
}

/// Writes the `clip-tool` MCP server into a client's config. Every other setting in the file stays.
public enum ClientConnect {
    public static let serverName = "clip-tool"

    /// The config file for a client, under `home`.
    public static func configFile(for client: AssistantClient, home: URL) -> URL {
        switch client {
        case .claude:
            home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        case .grok:
            home.appendingPathComponent(".grok/config.toml")
        case .chatgpt:
            home.appendingPathComponent(".codex/config.toml")
        case .cursor:
            home.appendingPathComponent(".cursor/mcp.json")
        }
    }

    /// Writes the Clip Tool server into the client's config, leaving every other setting in place.
    @discardableResult
    public static func install(launch: MCPLaunch, for client: AssistantClient, home: URL) throws -> URL {
        let url = configFile(for: client, home: home)
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ClipToolError.io("Could not create \(directory.path): \(error.localizedDescription)")
        }
        if client.usesJSON {
            let existing = try readData(at: url)
            let data = try mergeJSON(existing, launch: launch, client: client)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw ClipToolError.io("Could not write \(url.path): \(error.localizedDescription)")
            }
        } else {
            let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let text = mergeTOML(existing, launch: launch)
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                throw ClipToolError.io("Could not write \(url.path): \(error.localizedDescription)")
            }
        }
        return url
    }

    /// Whether the config already names the `clip-tool` server.
    public static func isInstalled(_ client: AssistantClient, home: URL) -> Bool {
        let url = configFile(for: client, home: home)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        if client.usesJSON {
            return text.contains("\"\(serverName)\"")
        }
        return text.contains("[mcp_servers.\(serverName)]")
    }

    public static func mergeJSON(_ data: Data?, launch: MCPLaunch, client: AssistantClient) throws -> Data {
        var root: [String: Any] = [:]
        if let data, !data.isEmpty {
            let trimmed = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let object: Any
                do {
                    object = try JSONSerialization.jsonObject(with: data)
                } catch {
                    throw ClipToolError.io("\(client.title)'s config isn't valid JSON, so it was left unchanged.")
                }
                guard let dictionary = object as? [String: Any] else {
                    throw ClipToolError.io("\(client.title)'s config isn't a JSON object, so it was left unchanged.")
                }
                root = dictionary
            }
        }
        if let servers = root["mcpServers"], !(servers is [String: Any]) {
            throw ClipToolError.io("\(client.title)'s mcpServers entry isn't an object, so the config was left unchanged.")
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        let entry: [String: Any] = ["command": launch.command, "args": launch.args]
        servers[serverName] = entry
        root["mcpServers"] = servers
        let encoded = try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return encoded + Data("\n".utf8)
    }

    public static func mergeTOML(_ original: String, launch: MCPLaunch) -> String {
        let normalized = original.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        let header = "[mcp_servers.\(serverName)]"
        let block = tomlBlock(launch)
        if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == header }) {
            var end = start + 1
            while end < lines.count {
                let trimmed = lines[end].trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("["), trimmed.hasSuffix("]") { break }
                end += 1
            }
            var updated = Array(lines[..<start])
            while updated.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                updated.removeLast()
            }
            if !updated.isEmpty { updated.append("") }
            updated.append(contentsOf: block)
            if end < lines.count {
                updated.append("")
                updated.append(contentsOf: lines[end...])
            }
            return finish(updated)
        }
        var updated = lines
        while updated.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            updated.removeLast()
        }
        if !updated.isEmpty { updated.append("") }
        updated.append(contentsOf: block)
        return finish(updated)
    }

    private static func readData(at url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw ClipToolError.io("Could not read \(url.path): \(error.localizedDescription)")
        }
    }

    private static func tomlBlock(_ launch: MCPLaunch) -> [String] {
        let args = launch.args.map(tomlString).joined(separator: ", ")
        return [
            "[mcp_servers.\(serverName)]",
            "command = \(tomlString(launch.command))",
            "args = [\(args)]",
        ]
    }

    private static func tomlString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func finish(_ lines: [String]) -> String {
        var text = lines.joined(separator: "\n")
        if !text.hasSuffix("\n") { text += "\n" }
        return text
    }
}
