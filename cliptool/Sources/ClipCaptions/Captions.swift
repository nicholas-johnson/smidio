import ClipToolCore
import ClipToolSpeech
import CryptoKit
import Foundation

typealias Args = [String: String]
func digest(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}
func json<T: Encodable>(_ value: T) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    return try e.encode(value)
}
func read<T: Decodable>(_ url: URL, fallback: T) throws -> T {
    guard FileManager.default.fileExists(atPath: url.path) else { return fallback }
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}
func number(_ args: Args, _ key: String, _ fallback: Double) throws -> Double {
    guard let raw = args[key] else { return fallback }
    guard let n = Double(raw), n.isFinite, n >= 0, n < 1e9 else {
        throw ClipToolError.io("Invalid " + key)
    }
    return n
}
struct Word: Codable, Equatable {
    var id = UUID().uuidString
    var text: String
    var start: Double
    var end: Double
}
struct Group: Codable {
    var source: String
    var clip: String
    var words: [Word]
    var start: Double
    var end: Double
}
struct Settings: Codable {
    var style = "default.css"
    var mode = "phrase"
    var maxWords = 6
    var pause = 0.4
}
struct Record: Codable {
    var signature: String
    var media: String
    var previous: [String]
}

func groupWords(_ words: [TranscriptWord], settings: Settings) -> [Group] {
    var groups: [Group] = []
    for (clip, items) in Dictionary(grouping: words, by: { $0.clip ?? "" }) {
        var group: Group?
        for w in items.sorted(by: { $0.start < $1.start }) {
            if let g = group, let last = g.words.last,
                g.words.count >= settings.maxWords || w.start - g.end > settings.pause
                    || (settings.mode == "phrase" && ".!?…".contains(last.text.suffix(1)))
            {
                groups.append(g)
                group = nil
            }
            var next = group ?? Group(source: w.media, clip: clip, words: [], start: w.start, end: w.end)
            next.words.append(
                Word(id: String(next.words.count), text: w.text, start: w.start, end: w.end))
            next.end = max(next.end, w.end)
            group = next
        }
        if let group { groups.append(group) }
    }
    return groups.sorted { ($0.start, $0.clip) < ($1.start, $1.clip) }
}

struct Workspace {
    var project: Project
    let dir: URL
    let settingsURL: URL
    let recordURL: URL
    var settings: Settings
    let record: Record?
    var oldOverlay: OverlayClip?
    var root: URL { project.root }
    var styles: URL { dir.appendingPathComponent("styles") }
    var styleURL: URL { styles.appendingPathComponent(settings.style) }
    var fps: Int { project.timeline.preset.fps }
    var frames: Int { Timebase.frames(project.timeline.duration, fps: fps) }

    init(_ path: String) throws {
        project = try ProjectStore.open(
            at: URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
        // Hidden split clips remain in the saved edit but do not contribute audio.
        if project.timeline.layout != .split { project.timeline.split = [] }
        dir = project.root.appendingPathComponent("captions")
        let name = digest(Data(project.active.utf8))
        settingsURL = dir.appendingPathComponent(name + ".json")
        recordURL = dir.appendingPathComponent(name + ".render.json")
        settings = try read(settingsURL, fallback: Settings())
        record = try read(recordURL, fallback: Optional<Record>.none)
        if let record {
            let paths = Set(record.previous + [record.media])
            oldOverlay = project.timeline.overlay.first { paths.contains($0.media) }
            project.timeline.overlay.removeAll { paths.contains($0.media) }
        }
        try FileManager.default.createDirectory(at: styles, withIntermediateDirectories: true)
        let css = styles.appendingPathComponent("default.css")
        if !FileManager.default.fileExists(atPath: css.path) {
            try Data(defaultStyle.utf8).write(to: css, options: .withoutOverwriting)
        }
        try validate()
    }
    func validate() throws {
        guard settings.style.hasSuffix(".css"), !settings.style.contains("/"),
            styleURL.resolvingSymlinksInPath().deletingLastPathComponent().path
                == styles.resolvingSymlinksInPath().path,
            settings.maxWords > 0, settings.pause >= 0, ["phrase", "fixed"].contains(settings.mode)
        else {
            throw ClipToolError.io(
                "Use a CSS filename in captions/styles, positive max-words, nonnegative pause and phrase or fixed mode"
            )
        }
    }
    mutating func configure(_ args: Args) throws {
        settings.style = args["style"] ?? settings.style
        settings.mode = args["mode"] ?? settings.mode
        if let raw = args["max-words"] { settings.maxWords = Int(raw) ?? 0 }
        settings.pause = try number(args, "pause", settings.pause)
        try validate()
        _ = try Data(contentsOf: styleURL)
        try json(settings).write(to: settingsURL, options: .atomic)
    }
    func file(_ media: String) -> URL {
        root.appendingPathComponent("transcripts/" + digest(Data(media.utf8)) + ".json")
    }
    func save(_ words: [Word], media: String) throws {
        try FileManager.default.createDirectory(
            at: file(media).deletingLastPathComponent(), withIntermediateDirectories: true)
        try json(words).write(to: file(media), options: .atomic)
    }
    func edit(_ args: Args) throws -> [Word] {
        let media = try MediaPaths.normalize(args["media"] ?? "")
        var words = try read(file(media), fallback: [Word]())
        if args["action"] == nil { return words }
        let index = words.firstIndex { $0.id == args["id"] }
        guard index != nil || args["action"] == "insert" else {
            throw ClipToolError.io("Unknown word ID")
        }
        switch args["action"] {
        case "delete": words.remove(at: index!)
        case "insert", "update":
            var word = Word(text: "", start: -1, end: -1)
            if args["action"] == "update" { word = words.remove(at: index!) }
            word.text = args["text"] ?? word.text
            word.start = try number(args, "start", word.start)
            word.end = try number(args, "end", word.end)
            guard word.start >= 0, word.end > word.start,
                !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw ClipToolError.io("Provide text and a positive time range") }
            words.append(word)
            words.sort { $0.start < $1.start }
        default: throw ClipToolError.io("Use insert, update or delete")
        }
        try save(words, media: media)
        return words
    }
    func groups(_ args: Args, generate: Bool) async throws -> [Group] {
        guard !Transcripts.soundClips(project.timeline).isEmpty else { return [] }
        let targets = try Transcripts.targets(in: project.timeline, clipID: nil, media: nil)
        var parts: [(target: TranscriptTarget, segments: [SpokenSegment])] = []
        for target in targets {
            let media = target.media
            let kind = try await DiskMediaCatalog(root: root).kind(of: media)
            if case .video(_, false) = kind { continue }
            if generate
                && (!FileManager.default.fileExists(atPath: file(media).path) || args["force"] == "true")
            {
                // An empty cut asks the speech service for the entire source, including unused ranges.
                var source = project
                source.timeline = Timeline(name: project.active, preset: project.timeline.preset)
                let result = try await TranscriptService.transcribe(
                    project: source, clipID: nil, media: media,
                    model: args["model"], language: args["language"], engine: args["engine"])
                try save(
                    result.words.map { Word(text: $0.text, start: $0.sourceIn, end: $0.sourceOut) },
                    media: media)
            }
            guard FileManager.default.fileExists(atPath: file(media).path) else {
                throw ClipToolError.io("Missing transcript: " + media)
            }
            let words = try read(file(media), fallback: [Word]())
            parts.append(
                (
                    target,
                    [
                        SpokenSegment(
                            words: words.map {
                                SpokenWord(text: $0.text, start: $0.start, end: $0.end, confidence: 1)
                            })
                    ]
                ))
        }
        return groupWords(
            Transcripts.assemble(timeline: project.timeline, parts: parts).words, settings: settings)
    }

    func signature(_ groups: [Group]) throws -> String {
        var data = try json(groups)
        data.append(try json(settings))
        data.append(try json(Transcripts.soundClips(project.timeline)))
        data.append(
            try json([
                frames, fps, Int(project.timeline.preset.pixelSize.width),
                Int(project.timeline.preset.pixelSize.height),
            ]))
        data.append(try Data(contentsOf: styleURL))
        // Styles can reference shared fonts and images under assets/.
        let assets = styles.appendingPathComponent("assets")
        for name in (FileManager.default.subpaths(atPath: assets.path) ?? []).sorted() {
            let url = assets.appendingPathComponent(name)
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                data.append(Data(name.utf8))
                data.append(try Data(contentsOf: url))
            }
        }
        return digest(data)
    }
    func status(_ signature: String?) -> String {
        guard let record,
            FileManager.default.fileExists(atPath: root.appendingPathComponent(record.media).path)
        else { return "missing" }
        return record.signature == signature ? "current" : "stale"
    }
}
