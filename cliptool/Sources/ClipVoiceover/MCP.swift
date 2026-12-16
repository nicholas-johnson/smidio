import ArgumentParser
import ClipToolCore
import Foundation
import CoreFoundation

struct MCP: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "mcp", abstract: "Serve voiceover_generate over stdio.")

    // Keep file and stdin input CLI-only. MCP accepts the script directly.
    static var properties: [String: Any] {
        [
            "project": ["type": "string", "description": "Clip Tool project folder"],
            "text": ["type": "string", "description": "Script to narrate"],
            "provider": ["type": "string", "enum": Provider.allCases.map(\.rawValue), "default": "native"] as [String: Any],
            "voice": ["type": "string", "description": "macOS voice name or OpenAI voice: " + OpenAI.voices.joined(separator: ", ")],
            "speed": ["type": "number", "minimum": SpeechSpeed.range.lowerBound,
                      "maximum": SpeechSpeed.range.upperBound, "default": 1,
                      "description": "Pitch-preserving playback speed multiplier. Non-default speeds require FFmpeg."] as [String: Any],
            "instructions": ["type": "string", "description": "OpenAI delivery instructions"],
        ]
    }

    static func call(_ params: [String: Any]) async throws -> String {
        guard params["name"] as? String == "voiceover_generate",
              let args = params["arguments"] as? [String: Any],
              args["project"] != nil, args["text"] != nil,
              Set(args.keys).isSubset(of: properties.keys) else {
            throw ClipToolError.io("Expected voiceover_generate with project and text.")
        }
        let options = try args.map { key, value -> String in
            if key == "speed" {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                    throw ClipToolError.io("Expected a numeric speed.")
                }
                return "--speed=\(number.doubleValue)"
            }
            guard let string = value as? String else { throw ClipToolError.io("Expected a string for \(key).") }
            return "--\(key)=\(string)"
        }
        let command = try Generate.parse(options)
        return try await command.result()
    }

    func run() async throws {
        while let line = readLine() {
            guard let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let id = request["id"] else { continue }
            let params = request["params"] as? [String: Any] ?? [:]
            var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
            switch request["method"] as? String {
            case "initialize":
                let version = params["protocolVersion"] as? String ?? ""
                let versions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
                reply["result"] = [
                    "protocolVersion": versions.contains(version) ? version : "2025-06-18",
                    "capabilities": ["tools": [String: String]()],
                    "serverInfo": ["name": "clip-tool-voiceover", "version": "1.0"],
                ] as [String: Any]
            case "tools/list":
                let schema: [String: Any] = ["type": "object", "properties": Self.properties,
                                             "required": ["project", "text"], "additionalProperties": false]
                let tool: [String: Any] = [
                    "name": "voiceover_generate",
                    "description": "Save a WAV in media without editing the timeline. Native is local. OpenAI sends text and instructions to OpenAI and may incur charges.",
                    "inputSchema": schema,
                ]
                reply["result"] = ["tools": [tool]]
            case "tools/call":
                do {
                    let text = try await Self.call(params)
                    reply["result"] = ["content": [["type": "text", "text": text]]]
                } catch {
                    let message = error is ClipToolError ? error.localizedDescription : Generate.message(for: error)
                    reply["result"] = ["isError": true, "content": [["type": "text", "text": message]]] as [String: Any]
                }
            case "ping": reply["result"] = [String: Any]()
            default: reply["error"] = ["code": -32601, "message": "Unknown method"] as [String: Any]
            }
            let data = try JSONSerialization.data(withJSONObject: reply)
            FileHandle.standardOutput.write(data + Data([10]))
        }
    }
}
