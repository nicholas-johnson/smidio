import Foundation

/// A project folder. `timeline` is the active cut, also stored in `timelines` under `active`.
public struct Project: Equatable, Sendable {
    public var root: URL
    /// Name of the timeline commands and the app edit.
    public var active: String
    public var timelines: [Timeline]
    /// The timeline currently being edited. Saved back into `timelines` by name.
    public var timeline: Timeline

    public init(root: URL, active: String, timelines: [Timeline], timeline: Timeline) {
        self.root = root
        self.active = active
        self.timelines = timelines
        self.timeline = timeline
    }

    public mutating func syncActive() {
        if let index = timelines.firstIndex(where: { TimelineName.same($0.name, timeline.name) }) {
            timelines[index] = timeline
            active = timeline.name
        } else if let index = timelines.firstIndex(where: { TimelineName.same($0.name, active) }) {
            var stored = timeline
            stored.name = timelines[index].name
            timeline = stored
            active = stored.name
            timelines[index] = stored
        } else {
            timelines.append(timeline)
            active = timeline.name
        }
    }
}

struct ProjectManifest: Codable, Equatable {
    var version: Int
    var active: String
    var timelines: [String]
}

/// Timeline names: letters, numbers, spaces, hyphens, and underscores, at most 80 characters. Comparison ignores case.
public enum TimelineName {
    public static func validate(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ClipToolError.io("A timeline needs a name.") }
        guard name.count <= 80 else { throw ClipToolError.io("Timeline names can be at most 80 characters.") }
        guard name.unicodeScalars.allSatisfy(isAllowed) else {
            throw ClipToolError.io("Timeline names use letters, numbers, spaces, hyphens, and underscores.")
        }
        return name
    }

    public static func fromFolder(_ folder: String) -> String {
        let scalars = folder.unicodeScalars.map { scalar -> Unicode.Scalar in
            isAllowed(scalar) ? scalar : " "
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .split(separator: " ")
            .joined(separator: " ")
        if collapsed.isEmpty { return "Main" }
        return String(collapsed.prefix(80))
    }

    public static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: .caseInsensitive) == .orderedSame
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == " "
    }
}

/// Reads and writes a project folder: `project.json`, `timelines/<name>.json`, and `media/`.
public enum ProjectStore {
    /// `project.json` in the project folder.
    public static func manifestURL(in root: URL) -> URL {
        root.appendingPathComponent("project.json")
    }

    public static func timelinesDirectory(in root: URL) -> URL {
        root.appendingPathComponent("timelines", isDirectory: true)
    }

    public static func timelineFile(named name: String, in root: URL) -> URL {
        timelinesDirectory(in: root).appendingPathComponent(name).appendingPathExtension("json")
    }

    /// Creates `media/`, one timeline named from the folder, and `project.json`. Fails when a project is already there.
    public static func create(at directory: URL, preset: Preset) throws -> Project {
        let directory = directory.standardizedFileURL
        if FileManager.default.fileExists(atPath: manifestURL(in: directory).path)
            || FileManager.default.fileExists(atPath: directory.appendingPathComponent("timeline.json").path)
        {
            throw ClipToolError.projectExists(directory.path)
        }
        do {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("media", isDirectory: true),
                withIntermediateDirectories: true
            )
        } catch {
            throw ClipToolError.io("Could not create \(directory.path): \(error.localizedDescription)")
        }
        let timeline = Timeline(name: TimelineName.fromFolder(directory.lastPathComponent), preset: preset)
        var project = Project(
            root: directory,
            active: timeline.name,
            timelines: [timeline],
            timeline: timeline
        )
        _ = try save(&project)
        return project
    }

    /// Opens `project.json`, or a legacy `timeline.json` when that is all the folder has.
    public static func open(at directory: URL) throws -> Project {
        let directory = directory.standardizedFileURL
        let manifest = manifestURL(in: directory)
        if FileManager.default.fileExists(atPath: manifest.path) {
            return try openManifest(at: directory)
        }
        let legacy = directory.appendingPathComponent("timeline.json")
        guard FileManager.default.fileExists(atPath: legacy.path) else {
            throw ClipToolError.notAProject(directory.path)
        }
        do {
            let timeline = try TimelineJSON.decode(Data(contentsOf: legacy))
            return Project(root: directory, active: timeline.name, timelines: [timeline], timeline: timeline)
        } catch let error as ClipToolError {
            throw error
        } catch {
            throw ClipToolError.io("Could not read \(legacy.path): \(error.localizedDescription)")
        }
    }

    /// Adds a timeline and makes it active.
    public static func addTimeline(named raw: String, preset: Preset, to project: inout Project) throws {
        let name = try TimelineName.validate(raw)
        if project.timelines.contains(where: { TimelineName.same($0.name, name) }) {
            throw ClipToolError.io("A timeline named \(name) already exists.")
        }
        project.syncActive()
        let timeline = Timeline(name: name, preset: preset)
        project.timelines.append(timeline)
        project.active = name
        project.timeline = timeline
        _ = try save(&project)
    }

    /// Saves the current timeline, then loads and activates the named one.
    public static func activate(_ raw: String, in project: inout Project) throws {
        let name = try TimelineName.validate(raw)
        guard let match = project.timelines.first(where: { TimelineName.same($0.name, name) }) else {
            throw ClipToolError.io("No timeline named \(name).")
        }
        if project.active == match.name, project.timeline.name == match.name {
            return
        }
        project.syncActive()
        let url = timelineFile(named: match.name, in: project.root)
        var next = match
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                next = try TimelineJSON.decode(Data(contentsOf: url))
            } catch let error as ClipToolError {
                throw error
            } catch {
                throw ClipToolError.io("Could not read \(url.path): \(error.localizedDescription)")
            }
            next.name = match.name
        }
        project.active = next.name
        project.timeline = next
        _ = try save(&project)
    }

    /// Deletes a timeline file. The project keeps at least one, and removing the active one selects the first that remains.
    public static func removeTimeline(named raw: String, from project: inout Project) throws {
        let name = try TimelineName.validate(raw)
        guard project.timelines.count > 1 else {
            throw ClipToolError.io("A project needs at least one timeline.")
        }
        guard let match = project.timelines.first(where: { TimelineName.same($0.name, name) }) else {
            throw ClipToolError.io("No timeline named \(name).")
        }
        project.syncActive()
        project.timelines.removeAll { $0.name == match.name }
        if project.active == match.name || project.timeline.name == match.name {
            project.active = project.timelines[0].name
            project.timeline = project.timelines[0]
        }
        _ = try save(&project)
        let file = timelineFile(named: match.name, in: project.root)
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                throw ClipToolError.io("Could not remove \(file.path): \(error.localizedDescription)")
            }
        }
    }

    /// Writes every timeline and `project.json`. A leftover `timeline.json` is removed. Returns the active timeline's JSON.
    @discardableResult
    public static func save(_ project: inout Project) throws -> Data {
        project.syncActive()
        let directory = timelinesDirectory(in: project.root)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ClipToolError.io("Could not create \(directory.path): \(error.localizedDescription)")
        }
        for timeline in project.timelines {
            let data: Data
            do {
                data = try TimelineJSON.data(timeline)
            } catch {
                throw ClipToolError.io("Could not encode the timeline: \(error.localizedDescription)")
            }
            let url = timelineFile(named: timeline.name, in: project.root)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw ClipToolError.io("Could not write \(url.path): \(error.localizedDescription)")
            }
        }
        let manifest = ProjectManifest(
            version: 1,
            active: project.active,
            timelines: project.timelines.map(\.name)
        )
        let manifestData: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            manifestData = try encoder.encode(manifest)
        } catch {
            throw ClipToolError.io("Could not encode the project: \(error.localizedDescription)")
        }
        let manifestFile = manifestURL(in: project.root)
        do {
            try manifestData.write(to: manifestFile, options: .atomic)
        } catch {
            throw ClipToolError.io("Could not write \(manifestFile.path): \(error.localizedDescription)")
        }
        let legacy = project.root.appendingPathComponent("timeline.json")
        if FileManager.default.fileExists(atPath: legacy.path) {
            try? FileManager.default.removeItem(at: legacy)
        }
        return try TimelineJSON.data(project.timeline)
    }

    /// Copies a file into `media/` and returns the project-relative path. A name collision becomes `name-2.ext`.
    public static func importMedia(from file: URL, into project: Project) throws -> String {
        let source = file.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ClipToolError.mediaNotFound(source.path)
        }
        let mediaDir = project.root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let ext = source.pathExtension
        let base = source.deletingPathExtension().lastPathComponent
        var filename = source.lastPathComponent
        if filename.isEmpty { filename = "media" }
        var dest = mediaDir.appendingPathComponent(filename)
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            if ext.isEmpty {
                filename = "\(base)-\(n)"
            } else {
                filename = "\(base)-\(n).\(ext)"
            }
            dest = mediaDir.appendingPathComponent(filename)
            n += 1
        }
        do {
            try FileManager.default.copyItem(at: source, to: dest)
        } catch {
            throw ClipToolError.io("Could not copy \(source.path): \(error.localizedDescription)")
        }
        return "media/\(filename)"
    }

    /// Applies an edit to the active timeline and saves the project.
    public static func apply(_ edit: Edit, to project: inout Project) async throws -> ApplyResult {
        let catalog = DiskMediaCatalog(root: project.root)
        let result = try await TimelineEditor.apply(edit, to: &project.timeline, media: catalog)
        _ = try save(&project)
        return result
    }

    /// Path stored in command output. Relative when the file lives in the project.
    public static func displayPath(_ url: URL, project: Project) -> String {
        let root = project.root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }

    private static func openManifest(at directory: URL) throws -> Project {
        let url = manifestURL(in: directory)
        let manifest: ProjectManifest
        do {
            manifest = try JSONDecoder().decode(ProjectManifest.self, from: Data(contentsOf: url))
        } catch {
            throw ClipToolError.io("Could not read \(url.path): \(error.localizedDescription)")
        }
        guard manifest.version == 1 else {
            throw ClipToolError.io("Unsupported project version \(manifest.version).")
        }
        guard !manifest.timelines.isEmpty else {
            throw ClipToolError.io("The project has no timelines.")
        }
        var timelines: [Timeline] = []
        for name in manifest.timelines {
            let file = timelineFile(named: name, in: directory)
            do {
                var timeline = try TimelineJSON.decode(Data(contentsOf: file))
                timeline.name = name
                timelines.append(timeline)
            } catch let error as ClipToolError {
                throw error
            } catch {
                throw ClipToolError.io("Could not read \(file.path): \(error.localizedDescription)")
            }
        }
        let active = timelines.first { TimelineName.same($0.name, manifest.active) }?.name ?? timelines[0].name
        guard let timeline = timelines.first(where: { $0.name == active }) else {
            throw ClipToolError.io("The active timeline is missing.")
        }
        return Project(root: directory, active: active, timelines: timelines, timeline: timeline)
    }
}
