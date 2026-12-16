import ClipToolCore
import Foundation

let fm = FileManager.default

func child(_ base: URL, _ path: String) throws -> URL {
    var url = base
    for component in path.components(separatedBy: "/") {
        guard !component.isEmpty, component != ".", component != "..", !component.contains("\0")
        else {
            throw Failure("Invalid relative path: \(path)")
        }
        url.appendPathComponent(component)
        if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw Failure("Symbolic links are disabled: \(path)")
        }
    }
    return url
}

typealias Object = [String: Any]

func dictionary(_ value: some Encodable) throws -> Object {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! Object
}

func writeJSON(_ object: Object, to url: URL) throws {
    try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        .write(
            to: url, options: .atomic)
}

func files(_ folder: URL, prefix: String = "") throws -> [String] {
    var paths = [String]()
    for name in try fm.contentsOfDirectory(atPath: folder.path).sorted() {
        let item = try child(folder, name)
        let values = try item.resourceValues(forKeys: [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard values.isSymbolicLink != true else { throw Failure("Links are disabled") }
        if values.isDirectory == true {
            paths += try files(item, prefix: prefix + name + "/")
        } else if values.isRegularFile == true {
            paths.append(prefix + name)
        } else {
            throw Failure("Unsupported source: \(name)")
        }
    }
    return paths
}

func snapshot(_ source: URL, to destination: URL) throws {
    let names = try files(source)
    guard names.contains("index.html") else { throw Failure("Missing index.html") }
    try fm.createDirectory(at: destination, withIntermediateDirectories: false)
    for name in names {
        let file = try child(destination, name)
        try fm.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: child(source, name), to: file)
    }
}

struct Request: Decodable {
    let project: String
    let name, source, path, text, base64: String?
    let version, width, height, fps: Int?
    let duration: Double?
    let transparent: Bool?
    let times: [Double]?

    func settings(_ folder: URL, preset: Preset) throws -> Settings {
        struct Defaults: Decodable {
            let duration: Double
            let transparent: Bool?
        }
        let file = try child(folder, "explainer.json")
        let defaults: Defaults
        do {
            defaults = try JSONDecoder().decode(Defaults.self, from: Data(contentsOf: file))
        } catch {
            throw Failure("Expected explainer.json with numeric duration in seconds")
        }
        let w = width ?? Int(preset.pixelSize.width)
        let h = height ?? Int(preset.pixelSize.height)
        let rate = fps ?? preset.fps
        let seconds = duration ?? defaults.duration
        guard (2...8192).contains(w), (2...8192).contains(h), w % 2 == 0, h % 2 == 0,
            (1...240).contains(rate), seconds > 0, seconds <= 86400
        else {
            throw Failure(
                "Expected even dimensions 2–8192, fps 1–240 and a positive duration up to 86400 seconds"
            )
        }
        return Settings(
            width: w, height: h, fps: rate, frames: max(1, Int((seconds * Double(rate)).rounded())),
            transparent: transparent ?? defaults.transparent ?? false)
    }
}

struct Workspace {
    let root: URL
    let preset: Preset
    let request: Request
    let base: URL

    init(_ r: Request) throws {
        guard r.project.hasPrefix("/") else { throw Failure("Use an absolute project path") }
        request = r
        let directory = URL(fileURLWithPath: r.project).standardizedFileURL
            .resolvingSymlinksInPath()
        root = directory
        preset = try ProjectStore.open(at: directory).timeline.preset
        base = try child(directory, "explainers")
    }

    func directory() throws -> URL {
        guard let name = request.name,
            name.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$", options: .regularExpression) != nil
        else {
            throw Failure("Supply a name using letters, digits, hyphens or underscores")
        }
        return try child(base, name)
    }

    func versions(_ dir: URL) throws -> [Int] {
        try fm.contentsOfDirectory(atPath: dir.path).compactMap {
            $0.first == "v" ? Int($0.dropFirst()) : nil
        }.sorted()
    }

    func source(_ dir: URL) throws -> URL {
        if let path = request.source {
            guard path.hasPrefix("/") else {
                throw Failure("Source must be an absolute folder path")
            }
            return URL(fileURLWithPath: path).resolvingSymlinksInPath()
        }
        if let v = request.version { return try child(dir, "v\(v)/source") }
        return try child(dir, "draft")
    }

    func create(_ dir: URL) throws -> Object {
        let draft = try child(dir, "draft")
        guard !fm.fileExists(atPath: dir.path) else { throw Failure("Explainer already exists") }
        let src = request.source == nil ? nil : try source(dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            if let src {
                try snapshot(src, to: draft)
            } else {
                try fm.createDirectory(at: draft, withIntermediateDirectories: false)
                try writeJSON(
                    [
                        "duration": request.duration ?? 5,
                        "transparent": request.transparent ?? false,
                    ],
                    to: child(draft, "explainer.json"))
                try Data("<script>window.render = ({time, progress}) => {}</script>".utf8).write(
                    to: child(draft, "index.html"))
            }
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return ["draft": draft.path]
    }

    func edit(_ action: String, dir: URL) throws -> Object {
        let folder = try source(dir)
        guard let path = request.path else {
            if action == "read" { return ["files": try files(folder)] }
            throw Failure("Provide a file path")
        }
        let file = try child(folder, path)
        if action == "read" {
            let data = try Data(contentsOf: file)
            if let string = String(data: data, encoding: .utf8) { return ["text": string] }
            return ["base64": data.base64EncodedString()]
        }
        guard request.source == nil, request.version == nil, fm.fileExists(atPath: folder.path)
        else {
            throw Failure("Only existing drafts can be changed")
        }
        let data: Data
        if let text = request.text, request.base64 == nil {
            data = Data(text.utf8)
        } else if let encoded = request.base64, request.text == nil,
            let decoded = Data(base64Encoded: encoded)
        {
            data = decoded
        } else {
            throw Failure("Supply text or base64")
        }
        try fm.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return ["path": path, "bytes": data.count]
    }
}
