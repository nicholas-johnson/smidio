import AppKit
import Darwin

public struct Result {
    public let json: Data
    public let images: [Data]

    init(_ object: Object, images: [Data] = []) throws {
        self.json = try JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        self.images = images
    }
}

@MainActor public func perform(_ action: String, arguments: Data) async throws -> Result {
    let request = try JSONDecoder().decode(Request.self, from: arguments)
    let store = try Workspace(request)
    // A directory lock coordinates drafts and version publication across CLI and MCP processes.
    let descriptor = open(store.root.path, O_RDONLY)
    guard descriptor >= 0 else { throw Failure("Cannot open project directory") }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
        throw Failure("Project busy. Retry after the current operation.")
    }
    if action == "list" {
        let names =
            fm.fileExists(atPath: store.base.path)
            ? try fm.contentsOfDirectory(atPath: store.base.path).sorted() : []
        var items = [Object]()
        for name in names where !name.hasPrefix(".") {
            let dir = try child(store.base, name)
            guard (try dir.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else {
                continue
            }
            items.append(["name": name, "versions": try store.versions(dir)])
        }
        return try Result(["explainers": items])
    }
    let dir = try store.directory()
    switch action {
    case "create": return try Result(store.create(dir))
    case "read", "write":
        guard request.source == nil else { throw Failure("Use a draft or version") }
        return try Result(store.edit(action, dir: dir))
    case "render", "preview": break
    default: throw Failure("Unknown operation: \(action)")
    }
    let source = try store.source(dir)
    guard fm.fileExists(atPath: source.path) else {
        throw Failure("Missing source folder: \(source.path)")
    }
    try fm.createDirectory(at: store.base, withIntermediateDirectories: true)
    let stage = store.base.appendingPathComponent(".stage-\(UUID())")
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    let frozen = stage.appendingPathComponent("source")
    try snapshot(source, to: frozen)
    let settings = try request.settings(frozen, preset: store.preset)
    let scene = Scene(root: frozen, settings: settings)
    defer { scene.close() }
    try await scene.open()
    var info = try dictionary(settings)
    info["duration"] = settings.duration
    info["codec"] = settings.transparent ? "hevcWithAlpha" : "h264"
    if action == "preview" {
        let times = request.times ?? [0, settings.duration / 2, settings.duration]
        guard (1...12).contains(times.count) else { throw Failure("Provide 1–12 preview times") }
        var images = [Data]()
        var indices = [Int]()
        for time in times {
            guard time >= 0, time <= settings.duration else {
                throw Failure("Preview time outside clip")
            }
            let i = min(settings.frames - 1, Int((time * Double(settings.fps)).rounded()))
            let image = try await scene.frame(i)
            let context = CGContext(
                data: nil, width: settings.width, height: settings.height, bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            guard let context else { throw Failure("Cannot allocate preview") }
            paint(image, context, settings)
            guard let cg = context.makeImage(),
                let data = NSBitmapImageRep(cgImage: cg).representation(
                    using: .png, properties: [:])
            else {
                throw Failure("Unable to encode PNG")
            }
            images.append(data)
            indices.append(i)
        }
        info["indices"] = indices
        return try Result(info, images: images)
    }
    let media = try child(store.root, "media")
    try fm.createDirectory(at: media, withIntermediateDirectories: true)
    if !fm.fileExists(atPath: dir.path) {
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        do { try snapshot(frozen, to: child(dir, "draft")) } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }
    var version = (try store.versions(dir).last ?? 0)
    var relative: String
    repeat {
        guard version < Int.max else { throw Failure("No version available") }
        version += 1
        relative = "media/\(dir.lastPathComponent)-v\(version).mov"
    } while fm.fileExists(atPath: store.root.appendingPathComponent(relative).path)
    let target = try child(store.root, relative)
    let movie = stage.appendingPathComponent("output.mov")
    try await Encoder(settings, to: movie).write(scene)
    info["version"] = version
    info["media"] = relative
    try writeJSON(info, to: stage.appendingPathComponent("render.json"))
    try Task.checkCancellation()
    try fm.moveItem(at: movie, to: target)
    do { try fm.moveItem(at: stage, to: child(dir, "v\(version)")) } catch {
        try? fm.removeItem(at: target)
        throw error
    }
    return try Result(info)
}
