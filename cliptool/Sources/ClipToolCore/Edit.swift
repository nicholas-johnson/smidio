import Foundation

/// What a project-relative path points at. `duration` is the file length in seconds.
public enum MediaKind: Equatable, Sendable {
    case video(duration: Double, hasAudio: Bool)
    case audio(duration: Double)
    case image(width: Int, height: Int)
}

/// What a range cut removes. `both` closes the gap in the picture and the sound. `picture` removes the picture and leaves the sound where it was. `sound` silences that range and leaves the picture.
public enum CutScope: String, Codable, Sendable, Equatable {
    case both
    case picture
    case sound
}

/// Resolves a `media/...` path to a video file or an image. `DiskMediaCatalog` reads the project folder.
public protocol MediaCatalog: Sendable {
    func kind(of relativePath: String) async throws -> MediaKind
}

/// One change to a timeline. Picture lanes pack from the left. Overlay and audio clips carry a start time. Every time snaps to the preset frame grid.
public enum Edit: Sendable {
    /// Insert a file that already lives under `media/`. `index` is the picture-lane position, or the overlay lane when `track` is `.overlay`. `start` is the overlay's timeline start.
    case add(
        track: Track,
        media: String,
        sourceIn: Double?,
        sourceOut: Double?,
        duration: Double?,
        index: Int?,
        start: Double?
    )
    /// Append an empty overlay lane, up to `Timeline.maxOverlayLanes`.
    case addOverlayLane
    /// Remove an empty overlay lane and shift higher lanes down. Lane 0 stays when it is the only one.
    case removeOverlayLane(Int)
    /// Change a picture or audio source range. For an image overlay, `duration` is required and the source points are ignored.
    case trim(id: String, sourceIn: Double?, sourceOut: Double?, duration: Double?)
    /// Moves an overlay or detached audio. When `duration` is set, the clip is resized. When `lane` is set, an overlay moves to that track.
    case shift(id: String, start: Double, duration: Double?, lane: Int?)
    /// Set an overlay's rectangle. Values are fractions of the frame and are clamped inside it.
    case place(id: String, x: Double, y: Double, width: Double, height: Double)
    /// Move a picture clip to `index` on its own lane. The lane stays packed.
    case reorder(id: String, index: Int)
    /// Cut a picture clip at a timeline time that falls strictly inside it.
    case split(id: String, at: Double)
    /// Remove a clip from any lane. A picture lane closes the gap.
    case remove(id: String)
    /// Copy a picture clip's source range onto a new audio clip and silence the picture. A slip is baked into where the new clip starts.
    case detachAudio(id: String)
    /// Mute, level, or slip the sound of a picture clip that still has its audio, or mute and level a clip on the audio lane.
    case setSound(id: String, muted: Bool?, gain: Double?, slip: Double?)
    /// Remove a timeline range. Times are seconds. `both` ripples the picture and the sound. `picture` ripples the picture and leaves the sound in place. `sound` silences that stretch and leaves the picture.
    case cut(from: Double, to: Double, scope: CutScope)
    /// Store a preset and snap every stored time onto its frame grid.
    case setPreset(Preset)
    /// Show one frame, or the video and split panes together. Split clips stay in the file either way.
    case setLayout(FrameLayout)
    /// Set when the split lane begins, how long the second pane takes to slide in and out, or both. A `transition` of 0 is a cut.
    case setSplit(start: Double?, transition: Double?)
}

/// Ids created by an edit. A split returns the left clip's existing id and the new right id.
public struct ApplyResult: Equatable, Sendable {
    public var createdIDs: [String]

    public init(createdIDs: [String] = []) {
        self.createdIDs = createdIDs
    }
}

/// Applies an `Edit` to a timeline. The caller saves. Adding to `split` turns split screen on. Audio clips come from `detachAudio`, `cut` when the picture is removed and the sound stays, or `add` on the audio track.
public enum TimelineEditor {
    public static func apply(
        _ edit: Edit,
        to timeline: inout Timeline,
        media: any MediaCatalog
    ) async throws -> ApplyResult {
        let fps = timeline.preset.fps
        switch edit {
        case let .add(track, path, sourceIn, sourceOut, duration, index, start):
            let relative = try MediaPaths.normalize(path)
            let kind = try await media.kind(of: relative)
            switch track {
            case .video, .split:
                let clip = try videoClip(
                    media: relative,
                    kind: kind,
                    sourceIn: sourceIn,
                    sourceOut: sourceOut,
                    duration: duration,
                    fps: fps,
                    existing: allIDs(timeline)
                )
                let count = track == .split ? timeline.split.count : timeline.video.count
                let dest = min(max(0, index ?? count), count)
                if track == .split {
                    timeline.split.insert(clip, at: dest)
                    timeline.layout = .split
                } else {
                    timeline.video.insert(clip, at: dest)
                }
                return ApplyResult(createdIDs: [clip.id])
            case .audio:
                let clip = try audioClip(
                    media: relative,
                    kind: kind,
                    sourceIn: sourceIn,
                    sourceOut: sourceOut,
                    duration: duration,
                    start: start,
                    fps: fps,
                    existing: allIDs(timeline)
                )
                timeline.audio.append(clip)
                return ApplyResult(createdIDs: [clip.id])
            case .overlay:
                let range = try videoClip(media: relative, kind: kind, sourceIn: sourceIn,
                    sourceOut: sourceOut, duration: duration, fps: fps, existing: allIDs(timeline))
                let clipDuration = Timebase.snap(range.sourceOut - range.sourceIn, fps: fps)
                let clipStart = Timebase.snap(max(0, start ?? 0), fps: fps)
                let lane = try overlayLane(index, start: clipStart, duration: clipDuration, timeline: timeline)
                var rect = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
                if case .image(let width, let height) = kind {
                    rect = Geometry.stagger(Geometry.defaultOverlayRect(imageWidth: width,
                        imageHeight: height, preset: timeline.preset), lane: lane)
                }
                if lane >= timeline.overlayLanes {
                    timeline.overlayLanes = lane + 1
                }
                var clip = OverlayClip(
                    id: nextID(prefix: "o", existing: allIDs(timeline)),
                    media: relative,
                    start: clipStart,
                    duration: clipDuration,
                    x: rect.x,
                    y: rect.y,
                    width: rect.width,
                    height: rect.height,
                    lane: lane
                )
                if clip.isMovie { clip.sourceIn = range.sourceIn }
                timeline.overlay.append(clip)
                return ApplyResult(createdIDs: [clip.id])
            }

        case let .trim(id, sourceIn, sourceOut, duration):
            if let located = lane(of: id, in: timeline) {
                let existing = clip(at: located, in: timeline)
                let kind = try await media.kind(of: existing.media)
                var clip = existing
                let limit = mediaLimit(kind, fps: fps)
                if let sourceIn {
                    clip.sourceIn = Timebase.snap(sourceIn, fps: fps)
                }
                if let sourceOut {
                    clip.sourceOut = Timebase.snap(sourceOut, fps: fps)
                } else if let duration {
                    clip.sourceOut = Timebase.snap(clip.sourceIn + duration, fps: fps)
                }
                try validateVideoRange(&clip, limit: limit, fps: fps)
                write(clip, at: located, in: &timeline)
                return ApplyResult()
            }
            if let index = timeline.audio.firstIndex(where: { $0.id == id }) {
                var clip = timeline.audio[index]
                let kind = try await media.kind(of: clip.media)
                let limit = mediaLimit(kind, fps: fps)
                let oldIn = clip.sourceIn
                if let sourceIn {
                    clip.sourceIn = Timebase.snap(sourceIn, fps: fps)
                }
                if let sourceOut {
                    clip.sourceOut = Timebase.snap(sourceOut, fps: fps)
                } else if let duration {
                    clip.sourceOut = Timebase.snap(clip.sourceIn + duration, fps: fps)
                }
                var probe = VideoClip(id: clip.id, media: clip.media, sourceIn: clip.sourceIn, sourceOut: clip.sourceOut)
                try validateVideoRange(&probe, limit: limit, fps: fps)
                clip.sourceIn = probe.sourceIn
                clip.sourceOut = probe.sourceOut
                clip.start = Timebase.snap(max(0, clip.start + (probe.sourceIn - oldIn)), fps: fps)
                timeline.audio[index] = clip
                return ApplyResult()
            }
            if let index = timeline.overlay.firstIndex(where: { $0.id == id }) {
                let overlay = timeline.overlay[index]
                if overlay.isMovie {
                    let kind = try await media.kind(of: overlay.media)
                    let end = sourceOut ?? (duration == nil ? overlay.sourceIn + overlay.duration : nil)
                    let range = try videoClip(media: overlay.media, kind: kind, sourceIn: sourceIn ?? overlay.sourceIn,
                        sourceOut: end, duration: duration, fps: fps, existing: [])
                    timeline.overlay[index].sourceIn = range.sourceIn
                    timeline.overlay[index].duration = Timebase.snap(range.sourceOut - range.sourceIn, fps: fps)
                    return ApplyResult()
                }
                guard let duration else {
                    throw ClipToolError.io("Overlay trim needs a duration.")
                }
                timeline.overlay[index].duration = try positiveDuration(duration, fps: fps)
                return ApplyResult()
            }
            throw ClipToolError.clipNotFound(id)

        case let .shift(id, start, duration, targetLane):
            if let index = timeline.audio.firstIndex(where: { $0.id == id }) {
                timeline.audio[index].start = Timebase.snap(max(0, start), fps: fps)
                if let duration {
                    let length = try positiveDuration(duration, fps: fps)
                    var clip = timeline.audio[index]
                    clip.sourceOut = Timebase.snap(clip.sourceIn + length, fps: fps)
                    let kind = try await media.kind(of: clip.media)
                    let limit = mediaLimit(kind, fps: fps)
                    var probe = VideoClip(id: clip.id, media: clip.media, sourceIn: clip.sourceIn, sourceOut: clip.sourceOut)
                    try validateVideoRange(&probe, limit: limit, fps: fps)
                    clip.sourceOut = probe.sourceOut
                    timeline.audio[index] = clip
                }
                return ApplyResult()
            }
            guard let index = timeline.overlay.firstIndex(where: { $0.id == id }) else {
                if lane(of: id, in: timeline) != nil {
                    throw ClipToolError.io("Clip \(id) stays with the picture. Detach its audio to move the sound.")
                }
                throw ClipToolError.clipNotFound(id)
            }
            let overlay = timeline.overlay[index]
            if let duration, overlay.isMovie {
                let range = try videoClip(media: overlay.media, kind: try await media.kind(of: overlay.media),
                    sourceIn: overlay.sourceIn, sourceOut: nil, duration: duration, fps: fps, existing: [])
                timeline.overlay[index].duration = Timebase.snap(range.sourceOut - range.sourceIn, fps: fps)
            } else if let duration {
                timeline.overlay[index].duration = try positiveDuration(duration, fps: fps)
            }
            timeline.overlay[index].start = Timebase.snap(max(0, start), fps: fps)
            if let targetLane {
                guard targetLane >= 0, targetLane < timeline.overlayLanes else {
                    throw ClipToolError.io("No overlay track \(targetLane).")
                }
                timeline.overlay[index].lane = targetLane
            }
            return ApplyResult()

        case let .place(id, x, y, width, height):
            guard let index = timeline.overlay.firstIndex(where: { $0.id == id }) else {
                if lane(of: id, in: timeline) != nil || timeline.audio.contains(where: { $0.id == id }) {
                    throw ClipToolError.notOverlayClip(id)
                }
                throw ClipToolError.clipNotFound(id)
            }
            let rect = Geometry.clamp(x: x, y: y, width: width, height: height)
            timeline.overlay[index].x = rect.x
            timeline.overlay[index].y = rect.y
            timeline.overlay[index].width = rect.width
            timeline.overlay[index].height = rect.height
            return ApplyResult()

        case let .reorder(id, index):
            guard let located = lane(of: id, in: timeline) else {
                if timeline.overlay.contains(where: { $0.id == id }) || timeline.audio.contains(where: { $0.id == id }) {
                    throw ClipToolError.notVideoTrackClip(id)
                }
                throw ClipToolError.clipNotFound(id)
            }
            var clips = laneClips(located.track, in: timeline)
            let clip = clips.remove(at: located.index)
            let dest = min(max(0, index), clips.count)
            clips.insert(clip, at: dest)
            writeLane(clips, track: located.track, in: &timeline)
            return ApplyResult()

        case let .split(id, at):
            guard let located = lane(of: id, in: timeline) else {
                if timeline.overlay.contains(where: { $0.id == id }) || timeline.audio.contains(where: { $0.id == id }) {
                    throw ClipToolError.notVideoTrackClip(id)
                }
                throw ClipToolError.clipNotFound(id)
            }
            let span = timeline.span(id: id)
            guard let span else { throw ClipToolError.clipNotFound(id) }
            let cut = Timebase.frames(at, fps: fps)
            let start = Timebase.frames(span.start, fps: fps)
            let end = Timebase.frames(span.end, fps: fps)
            guard cut > start, cut < end else { throw ClipToolError.splitNotInsideClip }
            let clip = clip(at: located, in: timeline)
            let sourceCutFrame = Timebase.frames(clip.sourceIn, fps: fps) + (cut - start)
            let left = VideoClip(
                id: clip.id,
                media: clip.media,
                sourceIn: clip.sourceIn,
                sourceOut: Timebase.seconds(sourceCutFrame, fps: fps),
                attached: clip.attached,
                sound: clip.sound
            )
            let right = VideoClip(
                id: nextID(prefix: "c", existing: allIDs(timeline)),
                media: clip.media,
                sourceIn: Timebase.seconds(sourceCutFrame, fps: fps),
                sourceOut: clip.sourceOut,
                attached: clip.attached,
                sound: clip.sound
            )
            var clips = laneClips(located.track, in: timeline)
            clips[located.index] = left
            clips.insert(right, at: located.index + 1)
            writeLane(clips, track: located.track, in: &timeline)
            return ApplyResult(createdIDs: [left.id, right.id])

        case let .remove(id):
            if let located = lane(of: id, in: timeline) {
                var clips = laneClips(located.track, in: timeline)
                clips.remove(at: located.index)
                writeLane(clips, track: located.track, in: &timeline)
                return ApplyResult()
            }
            if let index = timeline.overlay.firstIndex(where: { $0.id == id }) {
                timeline.overlay.remove(at: index)
                return ApplyResult()
            }
            if let index = timeline.audio.firstIndex(where: { $0.id == id }) {
                timeline.audio.remove(at: index)
                return ApplyResult()
            }
            throw ClipToolError.clipNotFound(id)

        case .addOverlayLane:
            guard timeline.overlayLanes < Timeline.maxOverlayLanes else {
                throw ClipToolError.io("A timeline can have \(Timeline.maxOverlayLanes) overlay tracks.")
            }
            timeline.overlayLanes += 1
            return ApplyResult()

        case let .removeOverlayLane(lane):
            guard timeline.overlayLanes > 1 else {
                throw ClipToolError.io("The timeline keeps one overlay track.")
            }
            guard lane >= 0, lane < timeline.overlayLanes else {
                throw ClipToolError.io("No overlay track \(lane).")
            }
            if timeline.overlay.contains(where: { $0.lane == lane }) {
                throw ClipToolError.io("Move or delete the clips on this overlay before removing it.")
            }
            timeline.overlayLanes -= 1
            for index in timeline.overlay.indices where timeline.overlay[index].lane > lane {
                timeline.overlay[index].lane -= 1
            }
            return ApplyResult()

        case let .detachAudio(id):
            var ids = allIDs(timeline)
            let created = try await detach(id, timeline: &timeline, media: media, ids: &ids)
            return ApplyResult(createdIDs: [created])

        case let .setSound(id, muted, gain, slip):
            guard muted != nil || gain != nil || slip != nil else {
                throw ClipToolError.io("Set muted, gain, or slip.")
            }
            if let i = timeline.overlay.firstIndex(where: { $0.id == id && $0.isMovie }) {
                guard slip == nil else { throw ClipToolError.io("Overlay audio follows the movie.") }
                if let muted { timeline.overlay[i].sound.muted = muted }
                if let gain { timeline.overlay[i].sound.gain = clampGain(gain) }
                return ApplyResult()
            }
            if var clip = foundAudio(id, in: timeline) {
                if slip != nil {
                    throw ClipToolError.io("Clip \(id) is on the audio lane. Move it to shift the sound.")
                }
                if let muted { clip.sound.muted = muted }
                if let gain { clip.sound.gain = clampGain(gain) }
                writeAudio(clip, in: &timeline)
                return ApplyResult()
            }
            guard let located = lane(of: id, in: timeline) else {
                if timeline.overlay.contains(where: { $0.id == id }) {
                    throw ClipToolError.io("Clip \(id) is an image and has no sound.")
                }
                throw ClipToolError.clipNotFound(id)
            }
            var clip = clip(at: located, in: timeline)
            if MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) {
                throw ClipToolError.noAudio(id)
            }
            guard clip.attached else { throw ClipToolError.audioAlreadyDetached(id) }
            if let muted { clip.sound.muted = muted }
            if let gain { clip.sound.gain = clampGain(gain) }
            if let slip { clip.sound.slip = clampSlip(slip, clip: clip, fps: fps) }
            write(clip, at: located, in: &timeline)
            return ApplyResult()

        case let .cut(from, to, scope):
            let cutStart = Timebase.frames(from, fps: fps)
            let cutEnd = Timebase.frames(to, fps: fps)
            guard cutEnd > cutStart else { throw ClipToolError.timeOutOfRange }
            var ids = allIDs(timeline)
            var created: [String] = []
            var changed = false
            if scope == .picture {
                let held = soundToHold(from: cutStart, timeline: timeline, fps: fps)
                for id in held {
                    created.append(try await detach(id, timeline: &timeline, media: media, ids: &ids))
                }
                changed = !held.isEmpty
            }
            if scope == .both || scope == .picture {
                changed = cutPicture(from: cutStart, to: cutEnd, dropInside: true, timeline: &timeline, fps: fps, ids: &ids, created: &created) || changed
            }
            if scope == .sound {
                changed = cutPicture(from: cutStart, to: cutEnd, dropInside: false, timeline: &timeline, fps: fps, ids: &ids, created: &created) || changed
            }
            if scope == .both || scope == .sound {
                changed = cutAudio(from: cutStart, to: cutEnd, ripple: scope == .both, timeline: &timeline, fps: fps, ids: &ids, created: &created) || changed
            }
            guard changed else { throw ClipToolError.io("Nothing plays in that range.") }
            return ApplyResult(createdIDs: created)

        case let .setPreset(preset):
            timeline.preset = preset
            snap(timeline: &timeline)
            return ApplyResult()

        case let .setLayout(layout):
            timeline.layout = layout
            return ApplyResult()

        case let .setSplit(start, transition):
            if let start {
                guard start.isFinite else { throw ClipToolError.io("The split start must be a time in seconds.") }
                timeline.splitStart = Timebase.snap(max(0, start), fps: fps)
            }
            if let transition {
                guard transition.isFinite else {
                    throw ClipToolError.io("The split transition must be a length in seconds.")
                }
                timeline.splitTransition = Timebase.snap(
                    min(max(0, transition), Timeline.maxSplitTransition),
                    fps: fps
                )
            }
            return ApplyResult()
        }
    }

    private static func overlayLane(
        _ requested: Int?,
        start: Double,
        duration: Double,
        timeline: Timeline
    ) throws -> Int {
        if let requested {
            guard requested >= 0 else {
                throw ClipToolError.io("Overlay lane must be 0 or greater.")
            }
            guard requested < Timeline.maxOverlayLanes else {
                throw ClipToolError.io("A timeline can have \(Timeline.maxOverlayLanes) overlay tracks.")
            }
            return requested
        }
        let end = start + duration
        let lanes = max(timeline.overlayLanes, 1)
        for lane in 0..<lanes {
            let busy = timeline.overlay.contains { clip in
                clip.lane == lane
                    && clip.start < end - 0.0001
                    && start < clip.start + clip.duration - 0.0001
            }
            if !busy { return lane }
        }
        guard lanes < Timeline.maxOverlayLanes else { return lanes - 1 }
        return lanes
    }

    private static func lane(of id: String, in timeline: Timeline) -> (track: Track, index: Int)? {
        if let index = timeline.video.firstIndex(where: { $0.id == id }) {
            return (.video, index)
        }
        if let index = timeline.split.firstIndex(where: { $0.id == id }) {
            return (.split, index)
        }
        return nil
    }

    private static func laneClips(_ track: Track, in timeline: Timeline) -> [VideoClip] {
        track == .split ? timeline.split : timeline.video
    }

    private static func clip(at located: (track: Track, index: Int), in timeline: Timeline) -> VideoClip {
        laneClips(located.track, in: timeline)[located.index]
    }

    private static func write(_ clip: VideoClip, at located: (track: Track, index: Int), in timeline: inout Timeline) {
        if located.track == .split {
            timeline.split[located.index] = clip
        } else {
            timeline.video[located.index] = clip
        }
    }

    private static func writeLane(_ clips: [VideoClip], track: Track, in timeline: inout Timeline) {
        if track == .split {
            timeline.split = clips
        } else {
            timeline.video = clips
        }
    }

    private static func videoClip(
        media: String,
        kind: MediaKind,
        sourceIn: Double?,
        sourceOut: Double?,
        duration: Double?,
        fps: Int,
        existing: Set<String>
    ) throws -> VideoClip {
        let `in` = Timebase.snap(max(0, sourceIn ?? 0), fps: fps)
        let out: Double
        let limit: Double?
        switch kind {
        case .audio:
            throw ClipToolError.io("\(media) is sound. Add it on the audio track.")
        case .video(let mediaDuration, _):
            limit = usableMediaDuration(mediaDuration, fps: fps)
            if let sourceOut {
                out = Timebase.snap(sourceOut, fps: fps)
            } else if let duration {
                out = Timebase.snap(`in` + duration, fps: fps)
            } else if let limit {
                out = limit
            } else {
                out = `in`
            }
        case .image:
            limit = nil
            if let sourceOut {
                out = Timebase.snap(sourceOut, fps: fps)
            } else {
                out = Timebase.snap(`in` + (duration ?? 5), fps: fps)
            }
        }
        var clip = VideoClip(
            id: nextID(prefix: "c", existing: existing),
            media: media,
            sourceIn: `in`,
            sourceOut: out
        )
        try validateVideoRange(&clip, limit: limit, fps: fps)
        return clip
    }

    private static func validateVideoRange(_ clip: inout VideoClip, limit: Double?, fps: Int) throws {
        if let limit {
            if clip.sourceOut > limit {
                clip.sourceOut = limit
            }
            if clip.sourceIn > limit {
                clip.sourceIn = max(0, Timebase.seconds(Timebase.frames(limit, fps: fps) - 1, fps: fps))
            }
        }
        if clip.sourceIn < 0 { clip.sourceIn = 0 }
        let inFrame = Timebase.frames(clip.sourceIn, fps: fps)
        var outFrame = Timebase.frames(clip.sourceOut, fps: fps)
        if outFrame <= inFrame {
            throw ClipToolError.timeOutOfRange
        }
        if let limit {
            let limitFrame = Timebase.frames(limit, fps: fps)
            if outFrame > limitFrame { outFrame = limitFrame }
            if outFrame <= inFrame { throw ClipToolError.timeOutOfRange }
        }
        clip.sourceIn = Timebase.seconds(inFrame, fps: fps)
        clip.sourceOut = Timebase.seconds(outFrame, fps: fps)
    }

    /// Largest whole frame count that still fits inside the file.
    private static func usableMediaDuration(_ seconds: Double, fps: Int) -> Double {
        let frames = Int((seconds * Double(fps) + 0.0001).rounded(.down))
        return Timebase.seconds(max(frames, 1), fps: fps)
    }

    private static func positiveDuration(_ duration: Double, fps: Int) throws -> Double {
        let snapped = Timebase.snap(duration, fps: fps)
        guard Timebase.frames(snapped, fps: fps) >= 1 else { throw ClipToolError.timeOutOfRange }
        return snapped
    }

    private static func snap(timeline: inout Timeline) {
        let fps = timeline.preset.fps
        for index in timeline.video.indices {
            timeline.video[index].sourceIn = Timebase.snap(timeline.video[index].sourceIn, fps: fps)
            timeline.video[index].sourceOut = Timebase.snap(timeline.video[index].sourceOut, fps: fps)
            timeline.video[index].sound.slip = Timebase.snap(timeline.video[index].sound.slip, fps: fps)
        }
        for index in timeline.split.indices {
            timeline.split[index].sourceIn = Timebase.snap(timeline.split[index].sourceIn, fps: fps)
            timeline.split[index].sourceOut = Timebase.snap(timeline.split[index].sourceOut, fps: fps)
            timeline.split[index].sound.slip = Timebase.snap(timeline.split[index].sound.slip, fps: fps)
        }
        for index in timeline.overlay.indices {
            timeline.overlay[index].start = Timebase.snap(max(0, timeline.overlay[index].start), fps: fps)
            timeline.overlay[index].duration = Timebase.snap(timeline.overlay[index].duration, fps: fps)
        }
        for index in timeline.audio.indices {
            timeline.audio[index].start = Timebase.snap(max(0, timeline.audio[index].start), fps: fps)
            timeline.audio[index].sourceIn = Timebase.snap(timeline.audio[index].sourceIn, fps: fps)
            timeline.audio[index].sourceOut = Timebase.snap(timeline.audio[index].sourceOut, fps: fps)
        }
        timeline.splitStart = Timebase.snap(max(0, timeline.splitStart), fps: fps)
        timeline.splitTransition = Timebase.snap(max(0, timeline.splitTransition), fps: fps)
    }

    private static func mediaLimit(_ kind: MediaKind, fps: Int) -> Double? {
        switch kind {
        case .video(let duration, _), .audio(let duration):
            return usableMediaDuration(duration, fps: fps)
        case .image:
            return nil
        }
    }

    private static func audioClip(
        media: String,
        kind: MediaKind,
        sourceIn: Double?,
        sourceOut: Double?,
        duration: Double?,
        start: Double?,
        fps: Int,
        existing: Set<String>
    ) throws -> AudioClip {
        let limit: Double
        switch kind {
        case .audio(let seconds):
            limit = usableMediaDuration(seconds, fps: fps)
        case .video(let seconds, let hasAudio):
            guard hasAudio else { throw ClipToolError.io("\(media) has no audio.") }
            limit = usableMediaDuration(seconds, fps: fps)
        case .image:
            throw ClipToolError.io("\(media) has no audio.")
        }
        let inn = Timebase.snap(max(0, sourceIn ?? 0), fps: fps)
        let out: Double
        if let sourceOut {
            out = Timebase.snap(sourceOut, fps: fps)
        } else if let duration {
            out = Timebase.snap(inn + duration, fps: fps)
        } else {
            out = limit
        }
        var probe = VideoClip(id: "probe", media: media, sourceIn: inn, sourceOut: out)
        try validateVideoRange(&probe, limit: limit, fps: fps)
        return AudioClip(
            id: nextID(prefix: "a", existing: existing),
            media: media,
            sourceIn: probe.sourceIn,
            sourceOut: probe.sourceOut,
            start: Timebase.snap(max(0, start ?? 0), fps: fps)
        )
    }

    private static func detach(
        _ id: String,
        timeline: inout Timeline,
        media: any MediaCatalog,
        ids: inout Set<String>
    ) async throws -> String {
        guard let located = lane(of: id, in: timeline) else {
            if timeline.overlay.contains(where: { $0.id == id }) || timeline.audio.contains(where: { $0.id == id }) {
                throw ClipToolError.notVideoTrackClip(id)
            }
            throw ClipToolError.clipNotFound(id)
        }
        var clip = clip(at: located, in: timeline)
        guard clip.attached else { throw ClipToolError.audioAlreadyDetached(id) }
        let kind = try await media.kind(of: clip.media)
        switch kind {
        case .image, .audio:
            throw ClipToolError.noAudio(id)
        case .video(_, let hasAudio):
            guard hasAudio else { throw ClipToolError.noAudio(id) }
        }
        guard let span = timeline.span(id: id) else { throw ClipToolError.clipNotFound(id) }
        let fps = timeline.preset.fps
        let baked = bakedSound(clip: clip, spanStart: span.start, fps: fps)
        let audioID = nextID(prefix: "a", existing: ids)
        ids.insert(audioID)
        timeline.audio.append(
            AudioClip(
                id: audioID,
                media: clip.media,
                sourceIn: baked.sourceIn,
                sourceOut: baked.sourceOut,
                start: baked.start,
                sound: ClipSound(muted: clip.sound.muted, gain: clip.sound.gain, slip: 0)
            )
        )
        clip.attached = false
        clip.sound = .unity
        write(clip, at: located, in: &timeline)
        return audioID
    }

    /// Where the attached sound actually plays, so detaching does not move it.
    private static func bakedSound(
        clip: VideoClip,
        spanStart: Double,
        fps: Int
    ) -> (start: Double, sourceIn: Double, sourceOut: Double) {
        let inFrame = Timebase.frames(clip.sourceIn, fps: fps)
        let length = max(1, Timebase.frames(clip.sourceOut, fps: fps) - inFrame)
        let limit = max(0, length - 1)
        var slip = Timebase.frames(clip.sound.slip, fps: fps)
        if slip > limit { slip = limit }
        if slip < -limit { slip = -limit }
        let origin = Timebase.frames(spanStart, fps: fps)
        if slip >= 0 {
            return (
                Timebase.seconds(origin + slip, fps: fps),
                Timebase.seconds(inFrame, fps: fps),
                Timebase.seconds(inFrame + length - slip, fps: fps)
            )
        }
        return (
            Timebase.seconds(origin, fps: fps),
            Timebase.seconds(inFrame - slip, fps: fps),
            Timebase.seconds(inFrame + length, fps: fps)
        )
    }

    private static func foundAudio(_ id: String, in timeline: Timeline) -> AudioClip? {
        timeline.audio.first { $0.id == id }
    }

    private static func writeAudio(_ clip: AudioClip, in timeline: inout Timeline) {
        guard let index = timeline.audio.firstIndex(where: { $0.id == clip.id }) else { return }
        timeline.audio[index] = clip
    }

    private static func clampGain(_ gain: Double) -> Double {
        guard gain.isFinite else { return 1 }
        return min(2, max(0, gain))
    }

    private static func clampSlip(_ slip: Double, clip: VideoClip, fps: Int) -> Double {
        let length = Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps)
        let limit = max(0, length - 1)
        var frames = Timebase.frames(slip, fps: fps)
        if frames > limit { frames = limit }
        if frames < -limit { frames = -limit }
        return Timebase.seconds(frames, fps: fps)
    }

    private static func pictureTracks(_ timeline: Timeline) -> [Track] {
        timeline.layout == .split ? [.video, .split] : [.video]
    }

    /// Attached clips whose sound would move if the picture after `cutStart` rippled.
    private static func soundToHold(from cutStart: Int, timeline: Timeline, fps: Int) -> [String] {
        var held: [String] = []
        for track in pictureTracks(timeline) {
            let clips = track == .split ? timeline.split : timeline.video
            let origin = track == .split ? max(0, Timebase.frames(timeline.splitStart, fps: fps)) : 0
            var frame = origin
            for clip in clips {
                let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
                let end = frame + length
                frame = end
                guard end > cutStart, clip.attached else { continue }
                guard !MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) else { continue }
                held.append(clip.id)
            }
        }
        return held
    }

    private static func cutPicture(
        from cutStart: Int,
        to cutEnd: Int,
        dropInside: Bool,
        timeline: inout Timeline,
        fps: Int,
        ids: inout Set<String>,
        created: inout [String]
    ) -> Bool {
        var changed = false
        for track in pictureTracks(timeline) {
            let origin = track == .split ? max(0, Timebase.frames(timeline.splitStart, fps: fps)) : 0
            let clips = track == .split ? timeline.split : timeline.video
            let rewritten = rewritePicture(
                clips,
                laneStart: origin,
                cutStart: cutStart,
                cutEnd: cutEnd,
                dropInside: dropInside,
                fps: fps,
                ids: &ids,
                created: &created
            )
            if rewritten.changed {
                changed = true
                writeLane(rewritten.clips, track: track, in: &timeline)
            }
        }
        return changed
    }

    private static func rewritePicture(
        _ clips: [VideoClip],
        laneStart: Int,
        cutStart: Int,
        cutEnd: Int,
        dropInside: Bool,
        fps: Int,
        ids: inout Set<String>,
        created: inout [String]
    ) -> (clips: [VideoClip], changed: Bool) {
        var frame = laneStart
        var result: [VideoClip] = []
        var changed = false
        for clip in clips {
            let inFrame = Timebase.frames(clip.sourceIn, fps: fps)
            let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - inFrame)
            let clipStart = frame
            let clipEnd = frame + length
            frame = clipEnd
            guard length > 0 else { continue }
            if clipEnd <= cutStart || clipStart >= cutEnd {
                result.append(clip)
                continue
            }
            let leftLen = max(0, cutStart - clipStart)
            let rightLen = max(0, clipEnd - cutEnd)
            let midLen = length - leftLen - rightLen
            if leftLen == 0, rightLen == 0 {
                if dropInside {
                    changed = true
                    continue
                }
                if clip.sound.muted {
                    result.append(clip)
                } else {
                    var muted = clip
                    muted.sound.muted = true
                    result.append(muted)
                    changed = true
                }
                continue
            }
            changed = true
            var keptOriginal = false
            func takeID() -> String {
                if !keptOriginal {
                    keptOriginal = true
                    return clip.id
                }
                let id = nextID(prefix: "c", existing: ids)
                ids.insert(id)
                created.append(id)
                return id
            }
            func piece(sourceIn: Int, sourceLength: Int, muted: Bool) -> VideoClip {
                var next = clip
                next.id = takeID()
                next.sourceIn = Timebase.seconds(sourceIn, fps: fps)
                next.sourceOut = Timebase.seconds(sourceIn + sourceLength, fps: fps)
                if muted { next.sound.muted = true }
                return next
            }
            if leftLen > 0 {
                result.append(piece(sourceIn: inFrame, sourceLength: leftLen, muted: false))
            }
            if midLen > 0, !dropInside {
                result.append(piece(sourceIn: inFrame + leftLen, sourceLength: midLen, muted: true))
            }
            if rightLen > 0 {
                result.append(piece(sourceIn: inFrame + leftLen + midLen, sourceLength: rightLen, muted: false))
            }
        }
        return (result, changed)
    }

    private static func cutAudio(
        from cutStart: Int,
        to cutEnd: Int,
        ripple: Bool,
        timeline: inout Timeline,
        fps: Int,
        ids: inout Set<String>,
        created: inout [String]
    ) -> Bool {
        let rewritten = rewriteAudio(
            timeline.audio,
            cutStart: cutStart,
            cutEnd: cutEnd,
            ripple: ripple,
            fps: fps,
            ids: &ids,
            created: &created
        )
        if rewritten.changed {
            timeline.audio = rewritten.clips
        }
        return rewritten.changed
    }

    private static func rewriteAudio(
        _ clips: [AudioClip],
        cutStart: Int,
        cutEnd: Int,
        ripple: Bool,
        fps: Int,
        ids: inout Set<String>,
        created: inout [String]
    ) -> (clips: [AudioClip], changed: Bool) {
        let ordered = clips.sorted { lhs, rhs in
            let left = Timebase.frames(lhs.start, fps: fps)
            let right = Timebase.frames(rhs.start, fps: fps)
            if left != right { return left < right }
            return lhs.id < rhs.id
        }
        var result: [AudioClip] = []
        var changed = false
        let delta = cutEnd - cutStart
        for clip in ordered {
            let start = Timebase.frames(clip.start, fps: fps)
            let inFrame = Timebase.frames(clip.sourceIn, fps: fps)
            let outFrame = Timebase.frames(clip.sourceOut, fps: fps)
            let length = max(0, outFrame - inFrame)
            let end = start + length
            guard length > 0 else { continue }
            if end <= cutStart || start >= cutEnd {
                var kept = clip
                if ripple, start >= cutEnd {
                    kept.start = Timebase.seconds(max(0, start - delta), fps: fps)
                    if kept.start != clip.start { changed = true }
                }
                result.append(kept)
                continue
            }
            changed = true
            let leftLen = max(0, cutStart - start)
            let rightLen = max(0, end - cutEnd)
            var keptOriginal = false
            func takeID() -> String {
                if !keptOriginal {
                    keptOriginal = true
                    return clip.id
                }
                let id = nextID(prefix: "a", existing: ids)
                ids.insert(id)
                created.append(id)
                return id
            }
            if leftLen > 0 {
                var left = clip
                left.id = takeID()
                left.sourceOut = Timebase.seconds(inFrame + leftLen, fps: fps)
                result.append(left)
            }
            if rightLen > 0 {
                var right = clip
                right.id = takeID()
                right.sourceIn = Timebase.seconds(outFrame - rightLen, fps: fps)
                right.start = Timebase.seconds(ripple ? cutStart : cutEnd, fps: fps)
                result.append(right)
            }
        }
        return (result, changed)
    }

    private static func allIDs(_ timeline: Timeline) -> Set<String> {
        Set(timeline.video.map(\.id) + timeline.split.map(\.id) + timeline.overlay.map(\.id) + timeline.audio.map(\.id))
    }

    private static func nextID(prefix: String, existing: Set<String>) -> String {
        var n = 1
        while existing.contains("\(prefix)\(n)") {
            n += 1
        }
        return "\(prefix)\(n)"
    }
}
