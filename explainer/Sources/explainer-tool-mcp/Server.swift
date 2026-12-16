import ExplainerCore
import Foundation

typealias Object = [String: Any]

@main struct Server {
    static let actions = [
        "create":
            "Create an editable draft with index.html and explainer.json (duration seconds and transparent boolean).",
        "list": "List project explainers and saved version numbers.",
        "read": "List files or read a relative path in a draft or numbered source version.",
        "write":
            "Write text or base64 to a draft file. Define window.render({time,progress,duration,frame,fps,width,height}) in index.html. Bundle all assets locally.",
        "preview": "Inspect PNG frames at times in seconds. Defaults to first, middle and last.",
        "render":
            "Save a new source version and MOV in media/. Returns a project-relative path. Leaves timeline unchanged.",
    ]
    static func properties(_ action: String) -> Object {
        var fields: Object = [
            "project": ["type": "string", "description": "Absolute Smidio project folder"]
        ]
        if action != "list" {
            fields["name"] = ["type": "string", "description": "Explainer slug"]
        }
        if ["read", "write"].contains(action) { fields["path"] = ["type": "string"] }
        if action == "write" {
            fields["text"] = ["type": "string"]
            fields["base64"] = ["type": "string"]
        }
        if ["create", "render", "preview"].contains(action) {
            fields["duration"] = ["type": "number"]
            fields["transparent"] = ["type": "boolean"]
        }
        if ["read", "preview", "render"].contains(action) {
            fields["version"] = ["type": "integer", "minimum": 1]
        }
        if action == "render" || action == "preview" {
            for key in ["width", "height", "fps"] { fields[key] = ["type": "integer"] }
        }
        if action == "preview" { fields["times"] = ["type": "array", "items": ["type": "number"]] }
        return fields
    }

    @MainActor static func reply(_ request: Object) async -> Object? {
        guard let id = request["id"] else { return nil }
        let params = request["params"] as? Object ?? [:]
        func error(_ code: Int, _ message: String) -> Object {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        }
        let result: Object
        switch request["method"] as? String {
        case "initialize":
            let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            let version = params["protocolVersion"] as? String ?? ""
            result = [
                "protocolVersion": versions.contains(version) ? version : versions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "explainer-tool", "version": "1.0.0"],
            ]
        case "ping": result = [:]
        case "tools/list":
            result = [
                "tools": actions.keys.sorted().map { action -> Object in
                    var required = ["project"]
                    if action != "list" { required.append("name") }
                    if action == "write" { required.append("path") }
                    let schema: Object = [
                        "type": "object", "properties": properties(action), "required": required,
                        "additionalProperties": false,
                    ]
                    return [
                        "name": "explainer_" + action, "description": actions[action]!,
                        "inputSchema": schema,
                    ]
                }
            ]
        case "tools/call":
            guard let name = params["name"] as? String, name.hasPrefix("explainer_"),
                let args = params["arguments"] as? Object, args["project"] is String
            else {
                return error(-32602, "Expected tool name and project arguments")
            }
            let action = String(name.dropFirst("explainer_".count))
            guard actions[action] != nil, args.keys.allSatisfy({ properties(action)[$0] != nil })
            else {
                return error(-32602, "Unknown tool or argument")
            }
            do {
                let output = try await perform(
                    action, arguments: JSONSerialization.data(withJSONObject: args))
                var content = [
                    ["type": "text", "text": String(decoding: output.json, as: UTF8.self)]
                ]
                for image in output.images {
                    content.append([
                        "type": "image", "mimeType": "image/png",
                        "data": image.base64EncodedString(),
                    ])
                }
                result = ["content": content]
            } catch {
                result = [
                    "isError": true,
                    "content": [["type": "text", "text": error.localizedDescription]],
                ]
            }
        default: return error(-32601, "Method not found")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    @MainActor static func main() async {
        while let line = readLine() {
            let response: Object
            if let input = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object {
                guard let message = await reply(input) else { continue }
                response = message
            } else {
                response = [
                    "jsonrpc": "2.0", "id": NSNull(),
                    "error": ["code": -32700, "message": "Invalid JSON"],
                ]
            }
            if var data = try? JSONSerialization.data(
                withJSONObject: response, options: .withoutEscapingSlashes)
            {
                data.append(10)
                FileHandle.standardOutput.write(data)
            }
        }
    }
}
