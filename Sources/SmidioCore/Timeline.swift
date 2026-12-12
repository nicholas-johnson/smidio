import Foundation

public enum Track: String, Codable, Sendable, Equatable {
    case video
    case split
    case overlay
    case audio
}

public struct VideoClip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var media: String
    public var sourceIn: Double
    public var sourceOut: Double
    /// When false, the clip's sound has been pulled onto the audio lane.
    public var attached: Bool

    public init(id: String, media: String, sourceIn: Double, sourceOut: Double, attached: Bool = true) {
        self.id = id
        self.media = media
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.attached = attached
    }

    enum CodingKeys: String, CodingKey {
        case id
        case media
        case sourceIn = "in"
        case sourceOut = "out"
        case attached
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        media = try container.decode(String.self, forKey: .media)
        sourceIn = try container.decode(Double.self, forKey: .sourceIn)
        sourceOut = try container.decode(Double.self, forKey: .sourceOut)
        attached = try container.decodeIfPresent(Bool.self, forKey: .attached) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(media, forKey: .media)
        try container.encode(sourceIn, forKey: .sourceIn)
        try container.encode(sourceOut, forKey: .sourceOut)
        if !attached {
            try container.encode(false, forKey: .attached)
        }
    }
}

public struct AudioClip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var media: String
    public var sourceIn: Double
    public var sourceOut: Double
    public var start: Double

    public init(id: String, media: String, sourceIn: Double, sourceOut: Double, start: Double) {
        self.id = id
        self.media = media
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.start = start
    }

    enum CodingKeys: String, CodingKey {
        case id
        case media
        case start
        case sourceIn = "in"
        case sourceOut = "out"
    }
}

public struct OverlayClip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var media: String
    public var start: Double
    public var duration: Double
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// 0 is the track next to the video. Higher tracks draw in front.
    public var lane: Int

    public init(
        id: String,
        media: String,
        start: Double,
        duration: Double,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        lane: Int = 0
    ) {
        self.id = id
        self.media = media
        self.start = start
        self.duration = duration
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.lane = lane
    }

    private enum CodingKeys: String, CodingKey {
        case id, media, start, duration, x, y, width, height, lane
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        media = try container.decode(String.self, forKey: .media)
        start = try container.decode(Double.self, forKey: .start)
        duration = try container.decode(Double.self, forKey: .duration)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        width = try container.decode(Double.self, forKey: .width)
        height = try container.decode(Double.self, forKey: .height)
        lane = try container.decodeIfPresent(Int.self, forKey: .lane) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(media, forKey: .media)
        try container.encode(start, forKey: .start)
        try container.encode(duration, forKey: .duration)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(lane, forKey: .lane)
    }

    public var rect: NormalizedRect {
        NormalizedRect(x: x, y: y, width: width, height: height)
    }
}

public struct ClipSpan: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var track: Track
    public var start: Double
    public var end: Double
    public var lane: Int

    public init(id: String, track: Track, start: Double, end: Double, lane: Int = 0) {
        self.id = id
        self.track = track
        self.start = start
        self.end = end
        self.lane = lane
    }
}

public struct Timeline: Codable, Equatable, Sendable {
    public static let maxOverlayLanes = 8

    public var version: Int
    public var name: String
    public var preset: Preset
    public var layout: FrameLayout
    public var video: [VideoClip]
    public var split: [VideoClip]
    public var overlay: [OverlayClip]
    public var audio: [AudioClip]
    public var overlayLanes: Int

    public init(
        version: Int = 1,
        name: String,
        preset: Preset,
        layout: FrameLayout = .single,
        video: [VideoClip] = [],
        split: [VideoClip] = [],
        overlay: [OverlayClip] = [],
        audio: [AudioClip] = [],
        overlayLanes: Int = 1
    ) {
        self.version = version
        self.name = name
        self.preset = preset
        self.layout = layout
        self.video = video
        self.split = split
        self.overlay = overlay
        self.audio = audio
        let used = (overlay.map(\.lane).max() ?? -1) + 1
        self.overlayLanes = max(1, overlayLanes, used)
    }

    public func spans() -> [ClipSpan] {
        let fps = preset.fps
        var result: [ClipSpan] = []
        result.append(contentsOf: laneSpans(video, track: .video, fps: fps))
        result.append(contentsOf: laneSpans(split, track: .split, fps: fps))
        for clip in audio {
            let startFrame = Timebase.frames(clip.start, fps: fps)
            let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
            result.append(
                ClipSpan(
                    id: clip.id,
                    track: .audio,
                    start: Timebase.seconds(startFrame, fps: fps),
                    end: Timebase.seconds(startFrame + length, fps: fps)
                )
            )
        }
        for clip in overlay {
            let startFrame = Timebase.frames(clip.start, fps: fps)
            let endFrame = Timebase.frames(clip.start + clip.duration, fps: fps)
            result.append(
                ClipSpan(
                    id: clip.id,
                    track: .overlay,
                    start: Timebase.seconds(startFrame, fps: fps),
                    end: Timebase.seconds(max(startFrame, endFrame), fps: fps),
                    lane: clip.lane
                )
            )
        }
        return result
    }

    public var duration: Double {
        let fps = preset.fps
        let placed = spans()
        let videoEnd = placed.filter { $0.track == .video }.map(\.end).max() ?? 0
        let splitEnd = layout == .split ? (placed.filter { $0.track == .split }.map(\.end).max() ?? 0) : 0
        let audioEnd = placed.filter { $0.track == .audio }.map(\.end).max() ?? 0
        let overlayEnd = overlay.map { Timebase.snap($0.start + $0.duration, fps: fps) }.max() ?? 0
        return max(videoEnd, splitEnd, audioEnd, overlayEnd)
    }

    private func laneSpans(_ clips: [VideoClip], track: Track, fps: Int) -> [ClipSpan] {
        var frame = 0
        var result: [ClipSpan] = []
        for clip in clips {
            let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
            let start = Timebase.seconds(frame, fps: fps)
            frame += length
            let end = Timebase.seconds(frame, fps: fps)
            result.append(ClipSpan(id: clip.id, track: track, start: start, end: end))
        }
        return result
    }

    public func span(id: String) -> ClipSpan? {
        spans().first { $0.id == id }
    }

    public func mediaPath(id: String) -> String? {
        video.first { $0.id == id }?.media
            ?? split.first { $0.id == id }?.media
            ?? audio.first { $0.id == id }?.media
            ?? overlay.first { $0.id == id }?.media
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case name
        case preset
        case layout
        case video
        case split
        case overlay
        case audio
        case overlayLanes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        name = try container.decode(String.self, forKey: .name)
        preset = try container.decode(Preset.self, forKey: .preset)
        layout = try container.decodeIfPresent(FrameLayout.self, forKey: .layout) ?? .single
        video = try container.decodeIfPresent([VideoClip].self, forKey: .video) ?? []
        split = try container.decodeIfPresent([VideoClip].self, forKey: .split) ?? []
        overlay = try container.decodeIfPresent([OverlayClip].self, forKey: .overlay) ?? []
        audio = try container.decodeIfPresent([AudioClip].self, forKey: .audio) ?? []
        let cap = Timeline.maxOverlayLanes
        for index in overlay.indices {
            overlay[index].lane = min(max(0, overlay[index].lane), cap - 1)
        }
        let used = (overlay.map(\.lane).max() ?? -1) + 1
        let stored = min(cap, try container.decodeIfPresent(Int.self, forKey: .overlayLanes) ?? 1)
        overlayLanes = max(1, stored, used)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(name, forKey: .name)
        try container.encode(preset, forKey: .preset)
        try container.encode(layout, forKey: .layout)
        try container.encode(video, forKey: .video)
        try container.encode(split, forKey: .split)
        try container.encode(overlay, forKey: .overlay)
        try container.encode(audio, forKey: .audio)
        try container.encode(overlayLanes, forKey: .overlayLanes)
    }
}

public struct TimelineSummary: Codable, Equatable, Sendable {
    public var name: String
    public var preset: Preset
    public var layout: FrameLayout
    public var orientation: Orientation
    public var duration: Double

    public init(_ timeline: Timeline) {
        name = timeline.name
        preset = timeline.preset
        layout = timeline.layout
        orientation = timeline.preset.orientation
        duration = timeline.duration
    }
}

public enum TimelineJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return encoder
    }

    public static func data(_ timeline: Timeline) throws -> Data {
        try encoder().encode(timeline)
    }

    public static func decode(_ data: Data) throws -> Timeline {
        let timeline = try JSONDecoder().decode(Timeline.self, from: data)
        guard timeline.version == 1 else {
            throw SmidioError.io("Unsupported timeline version \(timeline.version).")
        }
        return timeline
    }

    public static func string(_ timeline: Timeline) throws -> String {
        let data = try self.data(timeline)
        return String(decoding: data, as: UTF8.self)
    }
}

public enum JSONResult {
    public static func success(
        project: Project,
        createdIDs: [String] = [],
        media: String? = nil,
        output: String? = nil
    ) throws -> String {
        let timeline = project.timeline
        let timelineObject = try JSONSerialization.jsonObject(with: TimelineJSON.data(timeline))
        let spans = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(timeline.spans())
        )
        let summaries = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(project.timelines.map(TimelineSummary.init))
        )
        var payload: [String: Any] = [
            "ok": true,
            "active": project.active,
            "layout": timeline.layout.rawValue,
            "orientation": timeline.preset.orientation.rawValue,
            "duration": timeline.duration,
            "timelines": summaries,
            "timeline": timelineObject,
            "spans": spans,
        ]
        if !createdIDs.isEmpty {
            payload["createdIDs"] = createdIDs
        }
        if let media {
            payload["media"] = media
        }
        if let output {
            payload["output"] = output
        }
        return try stringify(payload)
    }

    public static func failure(_ message: String) -> String {
        (try? stringify(["ok": false, "error": message])) ?? "{\"ok\":false,\"error\":\"unknown\"}\n"
    }

    private static func stringify(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}
