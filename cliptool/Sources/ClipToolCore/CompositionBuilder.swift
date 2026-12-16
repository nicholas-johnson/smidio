import AVFoundation
import CryptoKit
import CoreGraphics
import Foundation

/// An image drawn for a stretch of the composition. `base` is a still on a picture lane. `overlay` is an overlay clip.
public struct StillPlacement: Sendable {
    public enum Role: String, Sendable {
        case base
        case overlay
    }

    public var id: String
    public var url: URL
    public var start: Double
    public var duration: Double
    /// Where the still sits when it first appears. Draw with `rect(at:)` to follow a split pane as it moves.
    public var rect: NormalizedRect
    public var role: Role
    public var lane: Int
    /// The still's path while its split pane slides in or out. Empty when it stays put.
    public var keyframes: [RectKeyframe]

    public init(
        id: String,
        url: URL,
        start: Double,
        duration: Double,
        rect: NormalizedRect,
        role: Role,
        lane: Int = 0,
        keyframes: [RectKeyframe] = []
    ) {
        self.id = id
        self.url = url
        self.start = start
        self.duration = duration
        self.rect = rect
        self.role = role
        self.lane = lane
        self.keyframes = keyframes
    }

    public func contains(_ time: Double) -> Bool {
        time >= start - 0.0001 && time < start + duration - 0.0001
    }
}

/// An `AVMutableComposition` plus the stills that have to be drawn on top. Playback, export, and screenshots all start here.
public struct CompositionBuild {
    public var composition: AVMutableComposition
    public var videoComposition: AVMutableVideoComposition
    public var audioMix: AVAudioMix?
    public var stills: [StillPlacement]
    public var duration: Double
}

/// Builds the active timeline into an AVFoundation composition at the preset's pixel size.
public enum CompositionBuilder {
    /// Assembles the active timeline. Still images are returned in `stills` for the caller to draw.
    public static func build(_ project: Project) async throws -> CompositionBuild {
        let timeline = project.timeline
        let fps = timeline.preset.fps
        let canvas = timeline.preset.pixelSize
        let plans = panePlans(timeline: timeline)
        let overlayFrames = timeline.overlay.map { Timebase.frames($0.start + $0.duration, fps: fps) }.max() ?? 0

        var loaded: [String: LoadedVideo] = [:]
        var sounds: [String: LoadedSound] = [:]
        for plan in plans {
            for clip in plan.clips where !isImage(clip) {
                if loaded[clip.media] != nil { continue }
                let url = try MediaPaths.resolve(clip.media, root: project.root)
                loaded[clip.media] = try await loadVideo(url)
            }
        }
        for clip in timeline.audio where loaded[clip.media] == nil && sounds[clip.media] == nil {
            if MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) {
                throw ClipToolError.noAudio(clip.id)
            }
            let url = try MediaPaths.resolve(clip.media, root: project.root)
            let source = try await loadAudioSource(url)
            if let video = source.video {
                loaded[clip.media] = video
            } else if let sound = source.sound {
                sounds[clip.media] = sound
            }
        }

        let composition = AVMutableComposition()
        var blank: Blank?
        var slices: [Slice] = []
        var stills: [StillPlacement] = []
        var paneFrames: [Int] = []
        var gains: [GainPoint] = []
        for plan in plans {
            let frames = try await assemble(
                plan: plan,
                timeline: timeline,
                project: project,
                composition: composition,
                loaded: loaded,
                blank: &blank,
                slices: &slices,
                stills: &stills,
                gains: &gains
            )
            paneFrames.append(frames)
        }

        let covered = paneFrames.max() ?? 0
        let totalFrames = max(covered, overlayFrames, audioEndFrame(timeline.audio, fps: fps))
        guard totalFrames > 0 else { throw ClipToolError.emptyTimeline }
        // Black wherever no picture lane plays: before a late split lane, or under an overlay or sound that runs on.
        let gaps = uncovered(slices, total: totalFrames)
        if !gaps.isEmpty {
            if blank == nil {
                blank = try await PlaceholderMovie.load()
            }
            guard let blank else { throw ClipToolError.io("Missing blank media for the timeline.") }
            try fill(gaps, fps: fps, composition: composition, blank: blank, slices: &slices)
        }

        for clip in timeline.overlay.sorted(by: { $0.lane < $1.lane }) {
            let url = try MediaPaths.resolve(clip.media, root: project.root)
            let start = Timebase.snap(clip.start, fps: fps)
            let duration = Timebase.snap(clip.duration, fps: fps)
            guard duration > 0 else { continue }
            stills.append(
                StillPlacement(
                    id: clip.id,
                    url: url,
                    start: start,
                    duration: duration,
                    rect: clip.rect,
                    role: .overlay,
                    lane: clip.lane
                )
            )
        }

        // When layers mix, draw them all in the same AV composition, in lane order.
        if timeline.overlay.contains(where: { $0.isMovie }) {
            for item in stills {
                let clip = timeline.overlay.first { $0.id == item.id }
                let movie = clip?.isMovie == true
                let url = movie ? item.url : try await stillMovie(item.url)
                let source = try await loadVideo(url)
                guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw ClipToolError.io("Cannot allocate overlay track") }
                let start = Timebase.frames(item.start, fps: fps)
                let length = Timebase.frames(item.duration, fps: fps)
                let at = cm(start, fps: fps)
                let duration = cm(length, fps: fps)
                let range = try await source.videoTrack.load(.timeRange)
                let requested = CMTimeRange(start: cm(Timebase.frames(clip?.sourceIn ?? 0, fps: fps), fps: fps), duration: duration)
                let part = movie ? requested.intersection(range) : range
                guard part.isValid, part.duration.seconds > 0,
                      !movie || part.duration.seconds + 1 / Double(fps) >= duration.seconds
                else { throw ClipToolError.io("Overlay exceeds movie duration: " + item.id) }
                try track.insertTimeRange(part, of: source.videoTrack, at: at)
                if part.duration != duration {
                    track.scaleTimeRange(CMTimeRange(start: at, duration: part.duration), toDuration: duration)
                }
                if let clip, !clip.sound.muted, clip.sound.gain > 0.0001, let audio = source.audioTrack,
                   let dest = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let sound = try await audio.load(.timeRange).intersection(requested)
                    if sound.isValid, sound.duration.seconds > 0 {
                        try dest.insertTimeRange(sound, of: audio, at: at + (sound.start - requested.start))
                        gains.append(GainPoint(track: dest, frame: start, gain: Float(clip.sound.gain)))
                    }
                }
                slices.insert(Slice(start: start, length: length, track: track, naturalSize: source.naturalSize,
                    preferred: source.preferredTransform, fit: .fit, pane: nil, placement: item), at: 0)
            }
            stills.removeAll()
        }

        try await insertDetachedAudio(
            timeline: timeline,
            composition: composition,
            loaded: loaded,
            sounds: sounds,
            gains: &gains
        )

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = canvas
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        videoComposition.instructions = try instructions(slices: slices, total: totalFrames, timeline: timeline)

        return CompositionBuild(
            composition: composition,
            videoComposition: videoComposition,
            audioMix: mix(from: gains, fps: fps),
            stills: stills,
            duration: Timebase.seconds(totalFrames, fps: fps)
        )
    }

    private struct PanePlan {
        var clips: [VideoClip]
        var pane: Pane
        /// The lane's first frame on the timeline.
        var offset: Int
    }

    private struct Slice {
        var start: Int
        var length: Int
        var track: AVMutableCompositionTrack
        var naturalSize: CGSize
        var preferred: CGAffineTransform
        var fit: Fit
        /// The pane the slice is drawn in, which moves while the split slides. Nil fills the frame.
        var pane: Pane?
        var placement: StillPlacement? = nil
    }

    private struct LoadedVideo {
        // The asset has to outlive the tracks. Insert fails if it is released first.
        var asset: AVAsset
        var videoTrack: AVAssetTrack
        var audioTrack: AVAssetTrack?
        var naturalSize: CGSize
        var preferredTransform: CGAffineTransform
    }

    private typealias Blank = (asset: AVURLAsset, video: AVAssetTrack, audio: AVAssetTrack, duration: CMTime)

    private static func panePlans(timeline: Timeline) -> [PanePlan] {
        var plans = [PanePlan(clips: timeline.video, pane: .primary, offset: 0)]
        if timeline.layout == .split {
            let offset = max(0, Timebase.frames(timeline.splitStart, fps: timeline.preset.fps))
            plans.append(PanePlan(clips: timeline.split, pane: .secondary, offset: offset))
        }
        return plans
    }

    private static func assemble(
        plan: PanePlan,
        timeline: Timeline,
        project: Project,
        composition: AVMutableComposition,
        loaded: [String: LoadedVideo],
        blank: inout Blank?,
        slices: inout [Slice],
        stills: inout [StillPlacement],
        gains: inout [GainPoint]
    ) async throws -> Int {
        let fps = timeline.preset.fps
        let placements = placements(for: plan.clips, fps: fps, from: plan.offset)
        guard !placements.isEmpty else { return 0 }
        let paneNeedsAudio = placements.contains { placement in
            let sound = placement.clip.sound
            return placement.clip.attached
                && !sound.muted
                && sound.gain > 0.0001
                && !placement.isImage
                && loaded[placement.clip.media]?.audioTrack != nil
        }
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ClipToolError.io("Could not create a video track.")
        }
        var compositionAudio: AVMutableCompositionTrack?
        if paneNeedsAudio {
            compositionAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        }

        for placement in placements {
            if placement.isImage || (blank == nil && paneNeedsAudio) {
                if blank == nil { blank = try await PlaceholderMovie.load() }
            }
            if placement.isImage {
                guard let blank else { throw ClipToolError.io("Missing blank media for a still.") }
                try insertBlank(
                    at: placement.startFrame,
                    length: placement.length,
                    fps: fps,
                    videoTrack: compositionVideo,
                    audioTrack: paneNeedsAudio ? compositionAudio : nil,
                    blank: blank
                )
                let url = try MediaPaths.resolve(placement.clip.media, root: project.root)
                stills.append(
                    StillPlacement(
                        id: placement.clip.id,
                        url: url,
                        start: Timebase.seconds(placement.startFrame, fps: fps),
                        duration: Timebase.seconds(placement.length, fps: fps),
                        rect: timeline.paneRect(
                            plan.pane,
                            progress: timeline.splitProgress(atFrame: placement.startFrame)
                        ),
                        role: .base,
                        keyframes: timeline.paneKeyframes(
                            plan.pane,
                            from: placement.startFrame,
                            to: placement.startFrame + placement.length
                        )
                    )
                )
                slices.append(
                    Slice(
                        start: placement.startFrame,
                        length: placement.length,
                        track: compositionVideo,
                        naturalSize: CGSize(width: 64, height: 64),
                        preferred: .identity,
                        fit: .fill,
                        pane: plan.pane
                    )
                )
            } else {
                guard let source = loaded[placement.clip.media] else {
                    throw ClipToolError.mediaNotFound(placement.clip.media)
                }
                let at = cm(placement.startFrame, fps: fps)
                let wanted = cm(placement.length, fps: fps)
                let trackRange = try await source.videoTrack.load(.timeRange)
                let requested = CMTimeRange(
                    start: cm(Timebase.frames(placement.clip.sourceIn, fps: fps), fps: fps),
                    duration: wanted
                )
                let sourceRange = trackRange.intersection(requested)
                guard sourceRange.isValid, sourceRange.duration.seconds > 0 else {
                    throw ClipToolError.io("Could not place \(placement.clip.media): it has no samples in that range.")
                }
                do {
                    try compositionVideo.insertTimeRange(sourceRange, of: source.videoTrack, at: at)
                } catch {
                    throw ClipToolError.io("Could not place \(placement.clip.media): \((error as NSError).localizedDescription)")
                }
                if abs(sourceRange.duration.seconds - wanted.seconds) > 0.0005 {
                    compositionVideo.scaleTimeRange(CMTimeRange(start: at, duration: sourceRange.duration), toDuration: wanted)
                }
                if paneNeedsAudio, let compositionAudio {
                    try await insertAttachedSound(
                        placement: placement,
                        source: source,
                        compositionAudio: compositionAudio,
                        fps: fps,
                        blank: &blank,
                        gains: &gains
                    )
                }
                slices.append(
                    Slice(
                        start: placement.startFrame,
                        length: placement.length,
                        track: compositionVideo,
                        naturalSize: source.naturalSize,
                        preferred: source.preferredTransform,
                        fit: timeline.preset.fit,
                        pane: plan.pane
                    )
                )
            }
        }
        return placements.last.map { $0.startFrame + $0.length } ?? 0
    }

    /// Frame ranges below `total` that no slice covers, in order.
    private static func uncovered(_ slices: [Slice], total: Int) -> [Range<Int>] {
        var gaps: [Range<Int>] = []
        var cursor = 0
        for slice in slices.sorted(by: { $0.start < $1.start }) {
            guard cursor < total else { break }
            if slice.start > cursor {
                gaps.append(cursor..<min(slice.start, total))
            }
            cursor = max(cursor, slice.start + slice.length)
        }
        if cursor < total {
            gaps.append(cursor..<total)
        }
        return gaps
    }

    /// Puts blank video on a track of its own for each gap, so the composition has picture from start to end.
    private static func fill(
        _ gaps: [Range<Int>],
        fps: Int,
        composition: AVMutableComposition,
        blank: Blank,
        slices: inout [Slice]
    ) throws {
        guard let track = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ClipToolError.io("Could not create a video track.")
        }
        // Earliest first: inserting ahead of existing media would push it later.
        for gap in gaps.sorted(by: { $0.lowerBound < $1.lowerBound }) where !gap.isEmpty {
            try insertBlank(
                at: gap.lowerBound,
                length: gap.count,
                fps: fps,
                videoTrack: track,
                audioTrack: nil,
                blank: blank
            )
            slices.append(
                Slice(
                    start: gap.lowerBound,
                    length: gap.count,
                    track: track,
                    naturalSize: CGSize(width: 64, height: 64),
                    preferred: .identity,
                    fit: .fill,
                    pane: nil
                )
            )
        }
    }

    private struct Placement {
        var clip: VideoClip
        var startFrame: Int
        var length: Int
        var isImage: Bool
    }

    private static func audioEndFrame(_ clips: [AudioClip], fps: Int) -> Int {
        var end = 0
        for clip in clips {
            let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
            let start = Timebase.frames(clip.start, fps: fps)
            end = max(end, start + length)
        }
        return end
    }

    private struct LoadedSound {
        var asset: AVAsset
        var track: AVAssetTrack
    }

    private struct GainPoint {
        var track: AVMutableCompositionTrack
        var frame: Int
        var gain: Float
    }

    private static func loadAudioSource(_ url: URL) async throws -> (video: LoadedVideo?, sound: LoadedSound?) {
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        if let video = videos.first {
            let natural = try await video.load(.naturalSize)
            let preferred = try await video.load(.preferredTransform)
            return (
                LoadedVideo(
                    asset: asset,
                    videoTrack: video,
                    audioTrack: audios.first,
                    naturalSize: natural,
                    preferredTransform: preferred
                ),
                nil
            )
        }
        guard let audio = audios.first else { throw ClipToolError.unsupportedMedia(url.lastPathComponent) }
        return (nil, LoadedSound(asset: asset, track: audio))
    }

    private static func insertAttachedSound(
        placement: Placement,
        source: LoadedVideo,
        compositionAudio: AVMutableCompositionTrack,
        fps: Int,
        blank: inout Blank?,
        gains: inout [GainPoint]
    ) async throws {
        let sound = placement.clip.sound
        let silent = !placement.clip.attached || sound.muted || sound.gain <= 0.0001 || source.audioTrack == nil
        if silent {
            if blank == nil { blank = try await PlaceholderMovie.load() }
            if let blank {
                try insertBlankAudio(
                    at: placement.startFrame,
                    length: placement.length,
                    fps: fps,
                    audioTrack: compositionAudio,
                    blank: blank
                )
            }
            return
        }
        guard let audio = source.audioTrack else { return }
        let inFrame = Timebase.frames(placement.clip.sourceIn, fps: fps)
        let limit = max(0, placement.length - 1)
        var slip = Timebase.frames(sound.slip, fps: fps)
        if slip > limit { slip = limit }
        if slip < -limit { slip = -limit }
        var audioStart = placement.startFrame
        var audioLength = placement.length
        var sourceFrame = inFrame
        if slip > 0 {
            if blank == nil { blank = try await PlaceholderMovie.load() }
            if let blank {
                try insertBlankAudio(
                    at: placement.startFrame,
                    length: slip,
                    fps: fps,
                    audioTrack: compositionAudio,
                    blank: blank
                )
            }
            audioStart += slip
            audioLength -= slip
        } else if slip < 0 {
            sourceFrame += -slip
            audioLength += slip
        }
        let at = cm(audioStart, fps: fps)
        let wanted = cm(audioLength, fps: fps)
        let trackRange = try await audio.load(.timeRange)
        let requested = CMTimeRange(start: cm(sourceFrame, fps: fps), duration: wanted)
        let audioRange = trackRange.intersection(requested)
        var placed = false
        if audioRange.isValid, audioRange.duration.seconds > 0 {
            do {
                try compositionAudio.insertTimeRange(audioRange, of: audio, at: at)
                if abs(audioRange.duration.seconds - wanted.seconds) > 0.0005 {
                    compositionAudio.scaleTimeRange(
                        CMTimeRange(start: at, duration: audioRange.duration),
                        toDuration: wanted
                    )
                }
                placed = true
                gains.append(GainPoint(track: compositionAudio, frame: audioStart, gain: Float(sound.gain)))
            } catch {
                placed = false
            }
        }
        if !placed {
            if blank == nil { blank = try await PlaceholderMovie.load() }
            if let blank {
                try insertBlankAudio(
                    at: audioStart,
                    length: audioLength,
                    fps: fps,
                    audioTrack: compositionAudio,
                    blank: blank
                )
            }
        }
        if slip < 0 {
            if blank == nil { blank = try await PlaceholderMovie.load() }
            if let blank {
                try insertBlankAudio(
                    at: audioStart + audioLength,
                    length: -slip,
                    fps: fps,
                    audioTrack: compositionAudio,
                    blank: blank
                )
            }
        }
    }

    private static func insertDetachedAudio(
        timeline: Timeline,
        composition: AVMutableComposition,
        loaded: [String: LoadedVideo],
        sounds: [String: LoadedSound],
        gains: inout [GainPoint]
    ) async throws {
        let fps = timeline.preset.fps
        for clip in timeline.audio {
            let length = Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps)
            guard length > 0, !clip.sound.muted, clip.sound.gain > 0.0001 else { continue }
            let audio = loaded[clip.media]?.audioTrack ?? sounds[clip.media]?.track
            guard let audio else { throw ClipToolError.noAudio(clip.id) }
            guard let track = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw ClipToolError.io("Could not create an audio track.")
            }
            let at = cm(Timebase.frames(clip.start, fps: fps), fps: fps)
            let wanted = cm(length, fps: fps)
            let trackRange = try await audio.load(.timeRange)
            let requested = CMTimeRange(start: cm(Timebase.frames(clip.sourceIn, fps: fps), fps: fps), duration: wanted)
            let sourceRange = trackRange.intersection(requested)
            guard sourceRange.isValid, sourceRange.duration.seconds > 0 else {
                throw ClipToolError.io("Could not place \(clip.media): it has no audio in that range.")
            }
            do {
                try track.insertTimeRange(sourceRange, of: audio, at: at)
            } catch {
                throw ClipToolError.io("Could not place \(clip.media): \((error as NSError).localizedDescription)")
            }
            if abs(sourceRange.duration.seconds - wanted.seconds) > 0.0005 {
                track.scaleTimeRange(CMTimeRange(start: at, duration: sourceRange.duration), toDuration: wanted)
            }
            gains.append(GainPoint(track: track, frame: Timebase.frames(clip.start, fps: fps), gain: Float(clip.sound.gain)))
        }
    }

    private static func mix(from gains: [GainPoint], fps: Int) -> AVMutableAudioMix? {
        guard gains.contains(where: { abs($0.gain - 1) > 0.001 }) else { return nil }
        let mix = AVMutableAudioMix()
        var grouped: [CMPersistentTrackID: AVMutableAudioMixInputParameters] = [:]
        for point in gains {
            let id = point.track.trackID
            let params = grouped[id] ?? AVMutableAudioMixInputParameters(track: point.track)
            params.setVolume(point.gain, at: cm(point.frame, fps: fps))
            grouped[id] = params
        }
        mix.inputParameters = Array(grouped.values)
        return mix
    }

    private static func placements(for clips: [VideoClip], fps: Int, from first: Int = 0) -> [Placement] {
        var frame = first
        var result: [Placement] = []
        for clip in clips {
            let length = max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
            guard length > 0 else { continue }
            result.append(
                Placement(
                    clip: clip,
                    startFrame: frame,
                    length: length,
                    isImage: isImage(clip)
                )
            )
            frame += length
        }
        return result
    }

    private static func isImage(_ clip: VideoClip) -> Bool {
        MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media))
    }

    private static func loadVideo(_ url: URL) async throws -> LoadedVideo {
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard let video = videos.first else { throw ClipToolError.unsupportedMedia(url.lastPathComponent) }
        let audios = try await asset.loadTracks(withMediaType: .audio)
        let natural = try await video.load(.naturalSize)
        let preferred = try await video.load(.preferredTransform)
        return LoadedVideo(
            asset: asset,
            videoTrack: video,
            audioTrack: audios.first,
            naturalSize: natural,
            preferredTransform: preferred
        )
    }

    private static func cm(_ frames: Int, fps: Int) -> CMTime {
        CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps))
    }

    private static func insertBlank(
        at frame: Int,
        length: Int,
        fps: Int,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        blank: Blank
    ) throws {
        let at = cm(frame, fps: fps)
        let source = CMTimeRange(start: .zero, duration: blank.duration)
        try videoTrack.insertTimeRange(source, of: blank.video, at: at)
        videoTrack.scaleTimeRange(CMTimeRange(start: at, duration: blank.duration), toDuration: cm(length, fps: fps))
        if let audioTrack {
            try insertBlankAudio(at: frame, length: length, fps: fps, audioTrack: audioTrack, blank: blank)
        }
    }

    private static func insertBlankAudio(
        at frame: Int,
        length: Int,
        fps: Int,
        audioTrack: AVMutableCompositionTrack,
        blank: Blank
    ) throws {
        let at = cm(frame, fps: fps)
        let source = CMTimeRange(start: .zero, duration: blank.duration)
        try audioTrack.insertTimeRange(source, of: blank.audio, at: at)
        audioTrack.scaleTimeRange(CMTimeRange(start: at, duration: blank.duration), toDuration: cm(length, fps: fps))
    }

    /// Where a slice is drawn for a given amount of split.
    private struct Pose {
        var transform: CGAffineTransform
        /// The part of the source that stays visible, in source pixels.
        var crop: CGRect
        /// False when the whole source already sits inside its pane.
        var isCropped: Bool
    }

    // One cached frame lets a still participate in the same layer stack as movies.
    private static func stillMovie(_ url: URL) async throws -> URL {
        let key = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("clip-still-" + key + ".mov")
        if FileManager.default.fileExists(atPath: cache.path) { return cache }
        guard let image = ImageFiles.cgImage(url) else { throw ClipToolError.unsupportedMedia(url.path) }
        let temp = cache.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        let size = CGSize(width: max(16, image.width + image.width % 2), height: max(16, image.height + image.height % 2))
        try await AlphaMovie.write(to: temp, size: size, fps: 30, count: 1) { _ in image }
        do { try FileManager.default.moveItem(at: temp, to: cache) }
        catch { if !FileManager.default.fileExists(atPath: cache.path) { throw error } }
        return cache
    }

    private static func pose(_ slice: Slice, frame: Int, progress: Double, timeline: Timeline) -> Pose {
        let canvas = timeline.preset.pixelSize
        if let item = slice.placement {
            let rect = item.rect(at: Timebase.seconds(frame, fps: timeline.preset.fps))
            let box = Geometry.pixelRect(rect, in: canvas, flipped: true)
            let source = CGRect(origin: .zero, size: slice.naturalSize)
            let oriented = source.applying(slice.preferred)
            let transform = slice.preferred
                .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
                .concatenating(CGAffineTransform(scaleX: box.width / oriented.width, y: box.height / oriented.height))
                .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY))
            return Pose(transform: transform, crop: source, isCropped: false)
        }
        // Video composition instructions use a top-left origin. Still layers do not.
        let viewport = slice.pane.map { pane in
            Geometry.pixelRect(timeline.paneRect(pane, progress: progress), in: canvas, flipped: true)
        } ?? CGRect(origin: .zero, size: canvas)
        let transform = VideoFit.transform(
            naturalSize: slice.naturalSize,
            preferred: slice.preferred,
            renderSize: viewport.size,
            viewport: viewport,
            mode: slice.fit
        )
        let source = CGRect(origin: .zero, size: slice.naturalSize)
        let whole = Pose(transform: transform, crop: source, isCropped: false)
        // A picture that fills its pane spills past it. Trim the spill so it stays off the other pane.
        if viewport.insetBy(dx: -0.5, dy: -0.5).contains(source.applying(transform)) {
            return whole
        }
        let visible = viewport.applying(transform.inverted()).intersection(source)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return whole }
        return Pose(transform: transform, crop: visible, isCropped: true)
    }

    private static func instructions(
        slices: [Slice],
        total: Int,
        timeline: Timeline
    ) throws -> [AVMutableVideoCompositionInstruction] {
        let fps = timeline.preset.fps
        let window = timeline.splitWindow
        let transitions = window?.transitions ?? []
        var points: Set<Int> = [0, total]
        for slice in slices {
            points.insert(max(0, slice.start))
            points.insert(min(total, slice.start + slice.length))
        }
        if let window {
            // Cut where the panes start and stop moving, so each instruction is either still or all motion.
            points.insert(window.start)
            points.insert(window.end)
            for range in transitions {
                points.insert(range.lowerBound)
                points.insert(range.upperBound)
            }
        }
        let ordered = points.filter { $0 >= 0 && $0 <= total }.sorted()
        var result: [AVMutableVideoCompositionInstruction] = []
        guard ordered.count >= 2 else {
            throw ClipToolError.io("The composition has no video.")
        }
        for index in 0..<(ordered.count - 1) {
            let start = ordered[index]
            let end = ordered[index + 1]
            guard end > start else { continue }
            let active = slices.filter { $0.start <= start && $0.start + $0.length >= end }
            guard !active.isEmpty else {
                throw ClipToolError.io("The composition is missing video at frame \(start).")
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cm(start, fps: fps), duration: cm(end - start, fps: fps))
            instruction.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            instruction.enablePostProcessing = true
            let moving = transitions.contains { $0.lowerBound <= start && end <= $0.upperBound }
            instruction.layerInstructions = active.map { slice in
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: slice.track)
                let poses = ((moving && (slice.pane != nil || slice.placement?.role == .base)) ? Array(start...end) : [start]).map { frame in
                    pose(slice, frame: frame, progress: window?.progress(atFrame: Double(frame)) ?? 0, timeline: timeline)
                }
                guard poses.count > 1 else {
                    layer.setTransform(poses[0].transform, at: cm(start, fps: fps))
                    if poses[0].isCropped {
                        layer.setCropRectangle(poses[0].crop, at: cm(start, fps: fps))
                    }
                    return layer
                }
                // A ramp is linear. One ramp per frame follows the eased curve.
                let cropped = poses.contains { $0.isCropped }
                for step in 0..<(poses.count - 1) {
                    let range = CMTimeRange(start: cm(start + step, fps: fps), duration: cm(1, fps: fps))
                    layer.setTransformRamp(
                        fromStart: poses[step].transform,
                        toEnd: poses[step + 1].transform,
                        timeRange: range
                    )
                    if cropped {
                        layer.setCropRectangleRamp(
                            fromStartCropRectangle: poses[step].crop,
                            toEndCropRectangle: poses[step + 1].crop,
                            timeRange: range
                        )
                    }
                }
                return layer
            }
            result.append(instruction)
        }
        return result
    }
}
