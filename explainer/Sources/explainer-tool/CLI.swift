import ExplainerCore
import Foundation

@main struct CLI {
    static let usage = """
        explainer-tool <create|list|read|write|preview|render> --project /absolute/project [--name slug]
          create:  [--source /web/folder] [--duration seconds] [--transparent true|false]
          read:    [--version number] [--path relative/file]
          write:   --path relative/file (--text string | --base64 data)
          preview, render: [--source /web/folder | --version number] [--duration seconds]
                           [--width pixels] [--height pixels] [--fps integer] [--transparent true|false]
          preview: [--times 0,1,2] [--output directory]
        """
    struct Invalid: LocalizedError {
        var errorDescription: String? { CLI.usage }
    }
    @MainActor static func main() async {
        var tokens = CommandLine.arguments.dropFirst()
        guard let action = tokens.popFirst(), action != "--help", !tokens.contains("--help") else {
            print(usage)
            return
        }
        do {
            var args = [String: Any]()
            var output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            while let key = tokens.popFirst() {
                guard key.hasPrefix("--"), let value = tokens.popFirst() else { throw Invalid() }
                let name = String(key.dropFirst(2))
                switch name {
                case "project", "name", "path", "text", "base64", "source": args[name] = value
                case "width", "height", "fps", "version":
                    guard let number = Int(value) else { throw Invalid() }
                    args[name] = number
                case "duration":
                    guard let number = Double(value) else { throw Invalid() }
                    args[name] = number
                case "transparent":
                    guard let flag = Bool(value) else { throw Invalid() }
                    args[name] = flag
                case "times":
                    args[name] = try value.components(separatedBy: ",").map { item -> Double in
                        guard let time = Double(item) else { throw Invalid() }
                        return time
                    }
                case "output": output = URL(fileURLWithPath: value)
                default: throw Invalid()
                }
            }
            guard args["project"] != nil, args["source"] == nil || args["version"] == nil else {
                throw Invalid()
            }
            let result = try await perform(
                action, arguments: JSONSerialization.data(withJSONObject: args))
            var json = result.json
            if !result.images.isEmpty {
                try FileManager.default.createDirectory(
                    at: output, withIntermediateDirectories: true)
                var object = try JSONSerialization.jsonObject(with: json) as! [String: Any]
                let prefix = UUID().uuidString
                object["images"] = try result.images.enumerated().map { index, data in
                    let url = output.appendingPathComponent("\(prefix)-\(index).png")
                    try data.write(to: url, options: .withoutOverwriting)
                    return url.path
                }
                json = try JSONSerialization.data(
                    withJSONObject: object, options: .withoutEscapingSlashes)
            }
            print(String(decoding: json, as: UTF8.self))
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
