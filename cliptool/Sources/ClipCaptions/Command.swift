import ClipToolCore
import ClipToolSpeech
import Foundation

@main struct Command {
    static let commands = [
        "configure": (
            "Set grouping and stylesheet, then transcribe missing recordings.",
            ["style", "mode", "pause", "max-words", "engine", "language", "model"]
        ),
        "transcribe": (
            "Transcribe missing recordings. Force overwrites edits.",
            ["force", "engine", "language", "model"]
        ),
        "words": (
            "List or edit source words. Actions: insert, update, delete. Times in seconds.",
            ["media", "action", "id", "text", "start", "end"]
        ),
        "preview": (
            "Render PNG at a time or a movie from/to in seconds.",
            ["at", "from", "to", "transparent", "engine", "language", "model"]
        ),
        "render": (
            "Generate a transparent movie. Place it using Clip Tool.", ["engine", "language", "model"]
        ),
        "status": ("Check render freshness for the active timeline.", [String]()),
    ]
    static let flags = ["transparent", "force"]
    static func encode(_ value: Any) throws -> String {
        String(
            decoding: try JSONSerialization.data(
                withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
    static func emit(_ value: Any) {
        print((try? encode(value)) ?? "{}")
        fflush(stdout)
    }
    @MainActor static func run(_ name: String, _ args: Args) async throws -> [String: Any] {
        guard let (_, keys) = commands[name],
            args.keys.allSatisfy({ keys.contains($0) || $0 == "project" })
        else {
            throw ClipToolError.io("Unknown command or option. See --help.")
        }
        var w = try Workspace(args["project"] ?? ".")
        switch name {
        case "words":
            return ["words": try JSONSerialization.jsonObject(with: json(w.edit(args)))]
        case "configure", "transcribe":
            if name == "configure" { try w.configure(args) }
            let groups = try await w.groups(args, generate: true)
            return [
                "groups": groups.count, "style": w.styleURL.path,
                "status": w.status(try w.signature(groups)),
            ]
        case "preview", "render":
            return try await w.render(args, preview: name == "preview")
        default:
            let signature = try? await w.signature(w.groups(args, generate: false))
            return [
                "status": w.status(signature), "media": w.record?.media ?? "",
                "placed": w.oldOverlay.map {
                    $0.media == w.record?.media && $0.start == 0 && $0.sourceIn == 0
                        && Timebase.frames($0.duration, fps: w.fps) == w.frames
                } ?? false,
                "overlay": w.oldOverlay?.id ?? "",
                "style": w.styleURL.path,
            ]
        }
    }
    @MainActor static func main() async {
        if NativeSpeech.isWorker {
            await NativeSpeech.runWorker()
            return
        }
        var tokens = CommandLine.arguments.dropFirst()
        guard let name = tokens.popFirst(), name != "--help" else {
            print(
                "clip-captions-tool <command> [--project PATH] [options]\n  mcp    Serve MCP over stdio")
            for key in commands.keys.sorted() {
                let (description, keys) = commands[key]!
                print(
                    "  " + key + " " + keys.map { "--" + $0 }.joined(separator: " ") + "\n    " + description)
            }
            return
        }
        if name == "mcp" {
            await serve()
            return
        }
        do {
            var args = Args()
            while let option = tokens.popFirst() {
                let key = String(option.dropFirst(2))
                guard option.hasPrefix("--"), let value = flags.contains(key) ? "true" : tokens.popFirst()
                else {
                    throw ClipToolError.io("Invalid option " + option)
                }
                args[key] = value
            }
            emit(try await run(name, args))
        } catch {
            emit(["error": String(describing: error)])
            exit(1)
        }
    }
    static var schemas: [[String: Any]] {
        commands.keys.sorted().map { name in
            let (description, keys) = commands[name]!
            var properties = [String: Any]()
            for key in keys + ["project"] {
                let numeric = ["at", "from", "to", "pause", "start", "end", "max-words"].contains(key)
                switch key {
                case "max-words": properties[key] = ["type": "integer", "minimum": 1] as [String: Any]
                case "action": properties[key] = ["type": "string", "enum": ["insert", "update", "delete"]] as [String: Any]
                case "mode": properties[key] = ["type": "string", "enum": ["phrase", "fixed"]] as [String: Any]
                case "engine": properties[key] = ["type": "string", "enum": ["native", "whisper"]] as [String: Any]
                case "style": properties[key] = ["type": "string", "description": "Filename in captions/styles"]
                case "media": properties[key] = ["type": "string", "description": "Project path such as media/talk.mov"]
                default: properties[key] = ["type": flags.contains(key) ? "boolean" : numeric ? "number" : "string"]
                }
            }
            return [
                "name": "captions_" + name, "description": description,
                "inputSchema": ["type": "object", "properties": properties, "required": name == "words" ? ["media"] : [], "additionalProperties": false]
                    as [String: Any],
            ]
        }
    }
    @MainActor static func serve() async {
        while let line = readLine() {
            guard let req = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                let id = req["id"]
            else { continue }
            var result = [String: Any]()
            switch req["method"] as? String {
            case "initialize":
                let params = req["params"] as? [String: Any]
                let requested = params?["protocolVersion"] as? String ?? ""
                let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]
                result = [
                    "protocolVersion": supported.contains(requested) ? requested : supported[0], "capabilities": ["tools": [String: String]()],
                    "serverInfo": ["name": "clip-captions-tool", "version": "1.0"],
                ]
            case "tools/list": result = ["tools": schemas]
            case "ping": break
            case "tools/call":
                do {
                    guard let p = req["params"] as? [String: Any], let name = p["name"] as? String,
                        name.hasPrefix("captions_")
                    else { throw ClipToolError.io("Expected captions tool") }
                    let arguments = p["arguments"] as? [String: Any] ?? [:]
                    let args = arguments.mapValues { v in
                        (v as? NSNumber).map {
                            CFGetTypeID($0) == CFBooleanGetTypeID() ? String($0.boolValue) : $0.stringValue
                        } ?? String(describing: v)
                    }
                    let value = try await run(String(name.dropFirst(9)), args)
                    var content = [["type": "text", "text": try encode(value)]]
                    if let path = value["preview"] as? String, path.hasSuffix(".png") {
                        content.append([
                            "type": "image", "mimeType": "image/png",
                            "data": try Data(contentsOf: URL(fileURLWithPath: path)).base64EncodedString(),
                        ])
                    }
                    result = ["content": content]
                } catch {
                    result = [
                        "isError": true, "content": [["type": "text", "text": String(describing: error)]],
                    ]
                }
            default:
                emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unknown method"]])
                continue
            }
            emit(["jsonrpc": "2.0", "id": id, "result": result])
        }
    }
}
