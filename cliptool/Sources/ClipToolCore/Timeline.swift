import Foundation

/// Where a clip lives. `video` and `split` are ordered picture lanes. `overlay` is an image or movie with its own start. `audio` is sound, detached from a picture or imported on its own.
public enum Track: String, Codable, Sendable, Equatable {
    case video
    case split
    case overlay
    case audio
}

/// How a clip's sound plays. `slip` is seconds: positive plays the sound later, negative plays it sooner. The picture does not move. `gain` of 1 is the recorded level.
public struct ClipSound: Codable, Equatable, Sendable {
    public var muted: Bool
    public var gain: Double
    public var slip: Double

    public static let unity = ClipSound(muted: false, gain: 1, slip: 0)

    public init(muted: Bool = false, gain: Double = 1, slip: Double = 0) {
        self.muted = muted
        self.gain = gain
        self.slip = slip
    }

    public var isDefault: Bool {
        !muted && abs(gain - 1) < 0.000_001 && abs(slip) < 0.000_001
    }
}

/// A clip on the video or split lane. `sourceIn` and `sourceOut` are seconds in the media file. The clip's timeline start is the sum of the clips before it.
public struct VideoClip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// Project-relative path, such as `media/clip.mp4`.
    public var media: String
    public var sourceIn: Double
    public var sourceOut: Double
    /// When false, the clip's sound has been pulled onto the audio lane.
    public var attached: Bool
    /// Heard while `attached` is true. Slip keeps the sound on this clip.
    public var sound: ClipSound

    public init(
        id: String,
        media: String,
        sourceIn: Double,
        sourceOut: Double,
        attached: Bool = true,
        sound: ClipSound = .unity
    ) {
        self.id = id
        self.media = media
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.attached = attached
        self.sound = sound
    }

    enum CodingKeys: String, CodingKey {
        case id
        case media
        case sourceIn = "in"
        case sourceOut = "out"
        case attached
        case sound
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        media = try container.decode(String.self, forKey: .media)
        sourceIn = try container.decode(Double.self, forKey: .sourceIn)
        sourceOut = try container.decode(Double.self, forKey: .sourceOut)
        attached = try container.decodeIfPresent(Bool.self, forKey: .attached) ?? true
        sound = try container.decodeIfPresent(ClipSound.self, forKey: .sound) ?? .unity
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
        if !sound.isDefault {
            try container.encode(sound, forKey: .sound)
        }
    }
}

/// Sound on the audio lane, detached from a picture or imported from a recording. `start` is the timeline time where it begins. `sourceIn` and `sourceOut` are seconds in the media file. Slip is not used: move `start` instead.
public struct AudioClip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var media: String
    public var sourceIn: Double
    public var sourceOut: Double
    public var start: Double
    public var sound: ClipSound

    public init(
        id: String,
        media: String,
        sourceIn: Double,
        sourceOut: Double,
        start: Double,
        sound: ClipSound = .unity
    ) {
        self.id = id
        self.media = media
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.start = start
        self.sound = sound
    }

    enum CodingKeys: String, CodingKey {
        case id
        case media
        case start
        case sourceIn = "in"
        case sourceOut = "out"
        case sound
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        media = try container.decode(String.self, forKey: .media)
        sourceIn = try container.decode(Double.self, forKey: .sourceIn)
        sourceOut = try container.decode(Double.self, forKey: .sourceOut)
        start = try container.decode(Double.self, forKey: .start)
        sound = try container.decodeIfPresent(ClipSound.self, forKey: .sound) ?? .unity
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(media, forKey: .media)
        try container.encode(sourceIn, forKey: .sourceIn)
        try container.encode(sourceOut, forKey: .sourceOut)
        try container.encode(start, forKey: .start)
        if !sound.isDefault {
            try container.encode(sound, forKey: .sound)
        }
    }
}

/// An image or movie drawn over the frame. `start` and `duration` are timeline seconds. `x`, `y`, `width`, and `height` are fractions of the frame, origin at the top left.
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
    public var sourceIn: Double = 0
    public var sound = ClipSound(muted: true)
    public var isMovie: Bool { !MediaPaths.isImageExtension(URL(fileURLWithPath: media)) }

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
        case id, media, start, duration, x, y, width, height, lane, sourceIn, sound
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
        sourceIn = try container.decodeIfPresent(Double.self, forKey: .sourceIn) ?? 0
        sound = try container.decodeIfPresent(ClipSound.self, forKey: .sound) ?? ClipSound(muted: true)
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
        if isMovie {
            try container.encode(sourceIn, forKey: .sourceIn)
            try container.encode(sound, forKey: .sound)
        }
        try container.encode(lane, forKey: .lane)
    }

    public var rect: NormalizedRect {
        NormalizedRect(x: x, y: y, width: width, height: height)
    }
}

/// Where a clip sits after the picture lanes are packed. `start` and `end` are timeline seconds.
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

/// One cut. Picture lanes are ordered lists. Overlay and audio clips carry their own start times. Version 1 is the only readable version.
public struct Timeline: Codable, Equatable, Sendable {
    /// Overlay lanes a timeline will hold. Lane numbers are 0 ..< this value.
    public static let maxOverlayLanes = 8

    public var version: Int
    public var name: String
    public var preset: Preset
    public var layout: FrameLayout
    public var video: [VideoClip]
    public var split: [VideoClip]
    /// When the split lane begins, in seconds. The screen is split exactly while that lane has clips.
    public var splitStart: Double
    /// How long the second pane takes to slide in, and to slide out, in seconds. Zero is a cut.
    public var splitTransition: Double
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
        splitStart: Double = 0,
        splitTransition: Double = Timeline.defaultSplitTransition,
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
        self.splitStart = splitStart
        self.splitTransition = splitTransition
        self.overlay = overlay
        self.audio = audio
        let used = (overlay.map(\.lane).max() ?? -1) + 1
        self.overlayLanes = max(1, overlayLanes, used)
    }

    /// Timeline ranges for every clip. Picture lanes are packed with no gaps: the video lane from time 0, the split lane from `splitStart`.
    public func spans() -> [ClipSpan] {
        let fps = preset.fps
        var result: [ClipSpan] = []
        result.append(contentsOf: laneSpans(video, track: .video, fps: fps))
        result.append(
            contentsOf: laneSpans(split, track: .split, fps: fps, from: max(0, Timebase.frames(splitStart, fps: fps)))
        )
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

    /// Latest end among the video lane, the split lane when the layout is split, detached audio, and overlays.
    public var duration: Double {
        let fps = preset.fps
        let placed = spans()
        let videoEnd = placed.filter { $0.track == .video }.map(\.end).max() ?? 0
        let splitEnd = layout == .split ? (placed.filter { $0.track == .split }.map(\.end).max() ?? 0) : 0
        let audioEnd = placed.filter { $0.track == .audio }.map(\.end).max() ?? 0
        let overlayEnd = overlay.map { Timebase.snap($0.start + $0.duration, fps: fps) }.max() ?? 0
        return max(videoEnd, splitEnd, audioEnd, overlayEnd)
    }

    private func laneSpans(_ clips: [VideoClip], track: Track, fps: Int, from first: Int = 0) -> [ClipSpan] {
        var frame = first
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
        case splitStart
        case splitTransition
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
        let storedStart = try container.decodeIfPresent(Double.self, forKey: .splitStart) ?? 0
        splitStart = storedStart.isFinite ? max(0, storedStart) : 0
        let storedTransition = try container.decodeIfPresent(Double.self, forKey: .splitTransition)
            ?? Timeline.defaultSplitTransition
        splitTransition = storedTransition.isFinite
            ? min(max(0, storedTransition), Timeline.maxSplitTransition)
            : Timeline.defaultSplitTransition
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
        try container.encode(splitStart, forKey: .splitStart)
        try container.encode(splitTransition, forKey: .splitTransition)
        try container.encode(overlay, forKey: .overlay)
        try container.encode(audio, forKey: .audio)
        try container.encode(overlayLanes, forKey: .overlayLanes)
    }
}

/// Name, preset, layout, orientation, and duration. This is the `timelines` array on command output.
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

/// Pretty-printed timeline JSON. `decode` accepts version 1 only.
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
            throw ClipToolError.io("Unsupported timeline version \(timeline.version).")
        }
        return timeline
    }

    public static func string(_ timeline: Timeline) throws -> String {
        let data = try self.data(timeline)
        return String(decoding: data, as: UTF8.self)
    }
}

/// The JSON object `clip-tool` and the MCP tools print after an edit. Failures are `{"ok": false, "error": "..."}`.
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
            "splitStart": timeline.splitStart,
            "splitTransition": timeline.splitTransition,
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
