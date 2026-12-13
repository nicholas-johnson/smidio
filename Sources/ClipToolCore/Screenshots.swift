import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture clip visible in a captured frame. Audio clips are omitted.
public struct ScreenshotCue: Equatable, Sendable {
    public var id: String
    public var track: Track

    public init(id: String, track: Track) {
        self.id = id
        self.track = track
    }
}

/// One composed JPEG. `time` is timeline seconds. `file` is the path relative to the project.
public struct ScreenshotFrame: Sendable {
    public var time: Double
    public var timecode: String
    /// Project-relative JPEG path.
    public var file: String
    public var path: String
    public var clips: [ScreenshotCue]
    public var jpeg: Data

    func object() -> [String: Any] {
        [
            "clips": clips.map { ["id": $0.id, "track": $0.track.rawValue] },
            "file": file,
            "path": path,
            "time": time,
            "timecode": timecode,
        ]
    }
}

/// The screenshots command's JSON, plus the JPEG bytes the MCP tool returns.
public struct ScreenshotSet: Sendable {
    public var fps: Int
    public var frames: [ScreenshotFrame]

    public func json() throws -> String {
        let object: [String: Any] = [
            "fps": fps,
            "frames": frames.map { $0.object() },
            "ok": true,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return ScreenshotJSON.shortenDoubles(String(decoding: data, as: UTF8.self)) + "\n"
    }
}

/// Chooses the timeline times to photograph. Explicit times win over a spread count. At most 12 explicit times, or 8 spread frames.
public enum ScreenshotPlan {
    public static let defaultCount = 4
    public static let maxCount = 8
    public static let maxExplicit = 12

    /// Timeline times to photograph. Explicit `times` or `at` win. Otherwise frames are spread across the clip or the timeline.
    public static func times(
        timeline: Timeline,
        clipID: String?,
        at: Double?,
        times requested: [Double],
        count: Int?
    ) throws -> [Double] {
        let fps = timeline.preset.fps
        let window = try window(timeline: timeline, clipID: clipID)
        let explicit = requested.isEmpty ? (at.map { [$0] } ?? []) : requested
        if !explicit.isEmpty {
            guard explicit.count <= maxExplicit else {
                throw ClipToolError.io("Ask for at most \(maxExplicit) frames.")
            }
            return try dedupe(explicit.map { Timebase.snap($0, fps: fps) }, window: window, fps: fps)
        }
        let wanted = min(max(count ?? defaultCount, 1), maxCount)
        return spread(count: wanted, window: window, fps: fps)
    }

    public static func visible(timeline: Timeline, at time: Double) -> [ScreenshotCue] {
        timeline.spans().compactMap { span in
            guard span.track != .audio else { return nil }
            guard time >= span.start - 0.0001, time < span.end - 0.0001 else { return nil }
            return ScreenshotCue(id: span.id, track: span.track)
        }
    }

    private static func window(timeline: Timeline, clipID: String?) throws -> (start: Double, end: Double) {
        if let clipID {
            guard let span = timeline.span(id: clipID) else { throw ClipToolError.clipNotFound(clipID) }
            return (span.start, span.end)
        }
        guard timeline.duration > 0 else { throw ClipToolError.emptyTimeline }
        return (0, timeline.duration)
    }

    private static func dedupe(_ times: [Double], window: (start: Double, end: Double), fps: Int) throws -> [Double] {
        let start = Timebase.frames(window.start, fps: fps)
        let end = Timebase.frames(window.end, fps: fps)
        guard end > start else { throw ClipToolError.timeOutOfRange }
        var seen: Set<Int> = []
        var result: [Double] = []
        for time in times {
            let frame = Timebase.frames(time, fps: fps)
            guard frame >= start, frame < end else { throw ClipToolError.timeOutOfRange }
            if seen.insert(frame).inserted {
                result.append(Timebase.seconds(frame, fps: fps))
            }
        }
        return result
    }

    private static func spread(count: Int, window: (start: Double, end: Double), fps: Int) -> [Double] {
        let start = Timebase.frames(window.start, fps: fps)
        let end = Timebase.frames(window.end, fps: fps)
        let length = max(0, end - start)
        guard length > 0 else { return [] }
        if count >= length {
            return (start..<end).map { Timebase.seconds($0, fps: fps) }
        }
        var frames: [Int] = []
        var seen: Set<Int> = []
        for index in 0..<count {
            let fraction = (Double(index) + 0.5) / Double(count)
            let offset = Int((Double(length) * fraction).rounded(.down))
            let frame = min(start + offset, end - 1)
            if seen.insert(frame).inserted {
                frames.append(frame)
            }
        }
        return frames.map { Timebase.seconds($0, fps: fps) }
    }
}

public enum Screenshots {
    /// Writes composed JPEGs of the active timeline. Each frame is the picture at that time, including split panes and overlays.
    public static func capture(
        project: Project,
        clipID: String?,
        at: Double?,
        times: [Double],
        count: Int?
    ) async throws -> ScreenshotSet {
        let timeline = project.timeline
        let fps = timeline.preset.fps
        let times = try ScreenshotPlan.times(timeline: timeline, clipID: clipID, at: at, times: times, count: count)
        guard !times.isEmpty else { throw ClipToolError.emptyTimeline }
        let build = try await CompositionBuilder.build(project)
        let generator = AVAssetImageGenerator(asset: build.composition)
        generator.videoComposition = build.videoComposition
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        let tolerance = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let directory = project.root.appendingPathComponent("screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var frames: [ScreenshotFrame] = []
        for time in times {
            let cm = CMTime(seconds: time, preferredTimescale: CMTimeScale(max(fps, 1)))
            let base: CGImage
            do {
                base = try await generator.image(at: cm).image
            } catch {
                throw ClipToolError.io("Could not capture \(Transcripts.timecode(time, fps: fps)): \(error.localizedDescription)")
            }
            let image = FrameCompositor.compose(base: base, stills: build.stills, at: time)
            let jpeg = try JPEG.encode(image)
            let timecode = Transcripts.timecode(time, fps: fps)
            let name = timecode.replacingOccurrences(of: ":", with: "-") + ".jpg"
            let url = directory.appendingPathComponent(name)
            do {
                try jpeg.write(to: url, options: .atomic)
            } catch {
                throw ClipToolError.io("Could not write \(url.path): \(error.localizedDescription)")
            }
            frames.append(
                ScreenshotFrame(
                    time: time,
                    timecode: timecode,
                    file: ProjectStore.displayPath(url, project: project),
                    path: url.path,
                    clips: ScreenshotPlan.visible(timeline: timeline, at: time),
                    jpeg: jpeg
                )
            )
        }
        return ScreenshotSet(fps: fps, frames: frames)
    }
}

enum FrameCompositor {
    static func compose(base: CGImage, stills: [StillPlacement], at time: Double) -> CGImage {
        let width = base.width
        let height = base.height
        guard width > 0, height > 0 else { return base }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return base }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        let canvas = CGSize(width: width, height: height)
        let active = stills.filter { $0.contains(time) }
        let ordered = active.enumerated().sorted { lhs, rhs in
            if lhs.element.role != rhs.element.role { return lhs.element.role == .base }
            if lhs.element.lane != rhs.element.lane { return lhs.element.lane < rhs.element.lane }
            return lhs.offset < rhs.offset
        }.map(\.element)
        for still in ordered {
            guard let image = ImageFiles.cgImage(still.url) else { continue }
            let rect = Geometry.pixelRect(still.rect(at: time), in: canvas, flipped: true)
            guard rect.width > 0, rect.height > 0 else { continue }
            context.draw(image, in: rect)
        }
        return context.makeImage() ?? base
    }
}

enum JPEG {
    static func encode(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ClipToolError.io("Could not encode a screenshot.")
        }
        let properties = [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw ClipToolError.io("Could not encode a screenshot.")
        }
        return data as Data
    }
}

enum ScreenshotJSON {
    static func shortenDoubles(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"-?\d+\.\d{6,}"#) else { return text }
        var result = text
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result), let value = Double(result[range]) else { continue }
            var formatted = String(format: "%.3f", value)
            while formatted.hasSuffix("0") { formatted.removeLast() }
            if formatted.hasSuffix(".") { formatted.removeLast() }
            result.replaceSubrange(range, with: formatted)
        }
        return result
    }
}
