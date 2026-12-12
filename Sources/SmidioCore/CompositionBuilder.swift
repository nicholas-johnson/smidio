import AVFoundation
import CoreGraphics
import Foundation

public struct StillPlacement: Sendable {
    public enum Role: String, Sendable {
        case base
        case overlay
    }

    public var id: String
    public var url: URL
    public var start: Double
    public var duration: Double
    public var rect: NormalizedRect
    public var role: Role
    public var lane: Int

    public init(
        id: String,
        url: URL,
        start: Double,
        duration: Double,
        rect: NormalizedRect,
        role: Role,
        lane: Int = 0
    ) {
        self.id = id
        self.url = url
        self.start = start
        self.duration = duration
        self.rect = rect
        self.role = role
        self.lane = lane
    }

    public func contains(_ time: Double) -> Bool {
        time >= start - 0.0001 && time < start + duration - 0.0001
    }
}

public struct CompositionBuild {
    public var composition: AVMutableComposition
    public var videoComposition: AVMutableVideoComposition
    public var stills: [StillPlacement]
    public var duration: Double
}

public enum CompositionBuilder {
    public static func build(_ project: Project) async throws -> CompositionBuild {
        let timeline = project.timeline
        let fps = timeline.preset.fps
        let canvas = timeline.preset.pixelSize
        let panes = Geometry.panes(layout: timeline.layout, canvas: canvas)
        let plans = panePlans(timeline: timeline, panes: panes, canvas: canvas)
        let overlayFrames = timeline.overlay.map { Timebase.frames($0.start + $0.duration, fps: fps) }.max() ?? 0

        var loaded: [String: LoadedVideo] = [:]
        for plan in plans {
            for clip in plan.clips where !isImage(clip) {
                if loaded[clip.media] != nil { continue }
                let url = try MediaPaths.resolve(clip.media, root: project.root)
                loaded[clip.media] = try await loadVideo(url)
            }
        }
        for clip in timeline.audio where loaded[clip.media] == nil {
            if MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) {
                throw SmidioError.noAudio(clip.id)
            }
            let url = try MediaPaths.resolve(clip.media, root: project.root)
            loaded[clip.media] = try await loadVideo(url)
        }

        let composition = AVMutableComposition()
        var blank: Blank?
        var slices: [Slice] = []
        var stills: [StillPlacement] = []
        var paneFrames: [Int] = []
        for plan in plans {
            let frames = try await assemble(
                plan: plan,
                timeline: timeline,
                project: project,
                composition: composition,
                loaded: loaded,
                blank: &blank,
                slices: &slices,
                stills: &stills
            )
            paneFrames.append(frames)
        }

        let covered = paneFrames.max() ?? 0
        let totalFrames = max(covered, overlayFrames, audioEndFrame(timeline.audio, fps: fps))
        guard totalFrames > 0 else { throw SmidioError.emptyTimeline }
        if totalFrames > covered {
            if blank == nil {
                blank = try await PlaceholderMovie.load()
            }
            guard let blank else { throw SmidioError.io("Missing blank media for the timeline tail.") }
            let host = slices.last { $0.start + $0.length == covered }
            try appendTail(
                from: covered,
                to: totalFrames,
                fps: fps,
                viewport: host?.viewport ?? CGRect(origin: .zero, size: canvas),
                track: host?.track,
                composition: composition,
                blank: blank,
                slices: &slices
            )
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

        try await insertDetachedAudio(timeline: timeline, composition: composition, loaded: loaded)

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = canvas
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        videoComposition.instructions = try instructions(slices: slices, total: totalFrames, fps: fps)

        return CompositionBuild(
            composition: composition,
            videoComposition: videoComposition,
            stills: stills,
            duration: Timebase.seconds(totalFrames, fps: fps)
        )
    }

    private struct PanePlan {
        var clips: [VideoClip]
        var normalized: NormalizedRect
        var viewport: CGRect
    }

    private struct Slice {
        var start: Int
        var length: Int
        var track: AVMutableCompositionTrack
        var naturalSize: CGSize
        var preferred: CGAffineTransform
        var fit: Fit
        var viewport: CGRect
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

    private static func panePlans(
        timeline: Timeline,
        panes: (primary: NormalizedRect, secondary: NormalizedRect?),
        canvas: CGSize
    ) -> [PanePlan] {
        // Video composition instructions use a top-left origin. Still layers do not.
        var plans = [
            PanePlan(
                clips: timeline.video,
                normalized: panes.primary,
                viewport: Geometry.pixelRect(panes.primary, in: canvas, flipped: true)
            ),
        ]
        if timeline.layout == .split, let secondary = panes.secondary {
            plans.append(
                PanePlan(
                    clips: timeline.split,
                    normalized: secondary,
                    viewport: Geometry.pixelRect(secondary, in: canvas, flipped: true)
                )
            )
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
        stills: inout [StillPlacement]
    ) async throws -> Int {
        let fps = timeline.preset.fps
        let placements = placements(for: plan.clips, fps: fps)
        guard !placements.isEmpty else { return 0 }
        let paneNeedsAudio = placements.contains { placement in
            placement.clip.attached
                && !placement.isImage
                && loaded[placement.clip.media]?.audioTrack != nil
        }
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw SmidioError.io("Could not create a video track.")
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
                guard let blank else { throw SmidioError.io("Missing blank media for a still.") }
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
                        rect: plan.normalized,
                        role: .base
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
                        viewport: plan.viewport
                    )
                )
            } else {
                guard let source = loaded[placement.clip.media] else {
                    throw SmidioError.mediaNotFound(placement.clip.media)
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
                    throw SmidioError.io("Could not place \(placement.clip.media): it has no samples in that range.")
                }
                do {
                    try compositionVideo.insertTimeRange(sourceRange, of: source.videoTrack, at: at)
                } catch {
                    throw SmidioError.io("Could not place \(placement.clip.media): \((error as NSError).localizedDescription)")
                }
                if abs(sourceRange.duration.seconds - wanted.seconds) > 0.0005 {
                    compositionVideo.scaleTimeRange(CMTimeRange(start: at, duration: sourceRange.duration), toDuration: wanted)
                }
                if paneNeedsAudio, let compositionAudio {
                    if placement.clip.attached, let audio = source.audioTrack {
                        let audioRange = (try? await audio.load(.timeRange))?.intersection(requested) ?? sourceRange
                        if audioRange.isValid, audioRange.duration.seconds > 0 {
                            do {
                                try compositionAudio.insertTimeRange(audioRange, of: audio, at: at)
                                if abs(audioRange.duration.seconds - wanted.seconds) > 0.0005 {
                                    compositionAudio.scaleTimeRange(
                                        CMTimeRange(start: at, duration: audioRange.duration),
                                        toDuration: wanted
                                    )
                                }
                            } catch {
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
                            }
                        }
                    } else {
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
                    }
                }
                slices.append(
                    Slice(
                        start: placement.startFrame,
                        length: placement.length,
                        track: compositionVideo,
                        naturalSize: source.naturalSize,
                        preferred: source.preferredTransform,
                        fit: timeline.preset.fit,
                        viewport: plan.viewport
                    )
                )
            }
        }
        return placements.last.map { $0.startFrame + $0.length } ?? 0
    }

    private static func appendTail(
        from: Int,
        to: Int,
        fps: Int,
        viewport: CGRect,
        track existing: AVMutableCompositionTrack?,
        composition: AVMutableComposition,
        blank: Blank,
        slices: inout [Slice]
    ) throws {
        guard to > from else { return }
        let track: AVMutableCompositionTrack
        if let existing {
            track = existing
        } else if let created = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) {
            track = created
        } else {
            throw SmidioError.io("Could not create a video track.")
        }
        let start = existing == nil ? 0 : from
        let length = to - start
        try insertBlank(
            at: start,
            length: length,
            fps: fps,
            videoTrack: track,
            audioTrack: nil,
            blank: blank
        )
        slices.append(
            Slice(
                start: start,
                length: length,
                track: track,
                naturalSize: CGSize(width: 64, height: 64),
                preferred: .identity,
                fit: .fill,
                viewport: existing == nil ? CGRect(origin: .zero, size: viewport.size) : viewport
            )
        )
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

    private static func insertDetachedAudio(
        timeline: Timeline,
        composition: AVMutableComposition,
        loaded: [String: LoadedVideo]
    ) async throws {
        let fps = timeline.preset.fps
        for clip in timeline.audio {
            let length = Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps)
            guard length > 0 else { continue }
            guard let source = loaded[clip.media] else { throw SmidioError.mediaNotFound(clip.media) }
            guard let audio = source.audioTrack else { throw SmidioError.noAudio(clip.id) }
            guard let track = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw SmidioError.io("Could not create an audio track.")
            }
            let at = cm(Timebase.frames(clip.start, fps: fps), fps: fps)
            let wanted = cm(length, fps: fps)
            let trackRange = try await audio.load(.timeRange)
            let requested = CMTimeRange(start: cm(Timebase.frames(clip.sourceIn, fps: fps), fps: fps), duration: wanted)
            let sourceRange = trackRange.intersection(requested)
            guard sourceRange.isValid, sourceRange.duration.seconds > 0 else {
                throw SmidioError.io("Could not place \(clip.media): it has no audio in that range.")
            }
            do {
                try track.insertTimeRange(sourceRange, of: audio, at: at)
            } catch {
                throw SmidioError.io("Could not place \(clip.media): \((error as NSError).localizedDescription)")
            }
            if abs(sourceRange.duration.seconds - wanted.seconds) > 0.0005 {
                track.scaleTimeRange(CMTimeRange(start: at, duration: sourceRange.duration), toDuration: wanted)
            }
        }
    }

    private static func placements(for clips: [VideoClip], fps: Int) -> [Placement] {
        var frame = 0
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
        guard let video = videos.first else { throw SmidioError.unsupportedMedia(url.lastPathComponent) }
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

    private static func instructions(slices: [Slice], total: Int, fps: Int) throws -> [AVMutableVideoCompositionInstruction] {
        var points: Set<Int> = [0, total]
        for slice in slices {
            points.insert(max(0, slice.start))
            points.insert(min(total, slice.start + slice.length))
        }
        let ordered = points.filter { $0 >= 0 && $0 <= total }.sorted()
        var result: [AVMutableVideoCompositionInstruction] = []
        guard ordered.count >= 2 else {
            throw SmidioError.io("The composition has no video.")
        }
        for index in 0..<(ordered.count - 1) {
            let start = ordered[index]
            let end = ordered[index + 1]
            guard end > start else { continue }
            let active = slices.filter { $0.start <= start && $0.start + $0.length >= end }
            guard !active.isEmpty else {
                throw SmidioError.io("The composition is missing video at frame \(start).")
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cm(start, fps: fps), duration: cm(end - start, fps: fps))
            instruction.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            instruction.enablePostProcessing = true
            instruction.layerInstructions = active.map { slice in
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: slice.track)
                let transform = VideoFit.transform(
                    naturalSize: slice.naturalSize,
                    preferred: slice.preferred,
                    renderSize: slice.viewport.size,
                    viewport: slice.viewport,
                    mode: slice.fit
                )
                layer.setTransform(transform, at: cm(start, fps: fps))
                return layer
            }
            result.append(instruction)
        }
        return result
    }
}
