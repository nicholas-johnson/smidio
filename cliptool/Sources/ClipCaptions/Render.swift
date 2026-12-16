import AVFoundation
import AppKit
import ClipToolCore

extension Workspace {
    @MainActor func render(_ args: Args, preview: Bool) async throws -> [String: Any] {
        let groups = try await groups(args, generate: true)
        let key = try signature(groups)
        let size = project.timeline.preset.pixelSize
        let single = preview && args["at"] != nil
        guard !single || (args["from"] == nil && args["to"] == nil) else {
            throw ClipToolError.io("Choose either --at or a range")
        }
        let first = preview ? Timebase.frames(try number(args, single ? "at" : "from", 0), fps: fps) : 0
        let end =
            single
            ? first + 1
            : preview
                ? Timebase.frames(
                    try number(args, "to", min(project.timeline.duration, Double(first) / Double(fps) + 3)),
                    fps: fps) : frames
        guard first < end, end <= frames else { throw ClipToolError.timeOutOfRange }
        let web = try await WebFrames(
            html: page(groups: groups, style: settings.style), size: size, base: styles)
        let id = UUID().uuidString
        let media = "media/overlays/" + id + ".mov"
        let movie = root.appendingPathComponent(media)
        let output = dir.appendingPathComponent("previews/" + id + (single ? ".png" : ".mov"))
        let fm = FileManager.default
        for path in [movie, output] {
            try fm.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var published = false
        defer { if !published { try? fm.removeItem(at: movie) } }
        func timestamp(_ i: Int) -> Double { Double(first + i) / Double(fps) }
        let transparent = args["transparent"] == "true"
        if !single || !transparent {
            try await AlphaMovie.write(to: movie, size: size, fps: fps, count: end - first) { i in
                try await web.frame(timestamp(i))
            }
        }
        if !preview {
            let latest = try Workspace(root.path)
            guard latest.project.active == project.active, latest.record?.media == record?.media,
                try await latest.signature(latest.groups([:], generate: false)) == key
            else {
                throw ClipToolError.io("Inputs changed during rendering. Render again.")
            }
            let history = record.map { $0.previous + [$0.media] } ?? []
            try json(Record(signature: key, media: media, previous: history)).write(
                to: recordURL, options: .atomic)
            published = true
            return [
                "media": media, "frames": frames, "status": "current", "replace": oldOverlay?.id ?? "",
            ]
        }
        if transparent {
            if single {
                try png(try await web.frame(timestamp(0)), to: output)
            } else {
                try fm.moveItem(at: movie, to: output)
            }
        } else {
            var cut = project
            let lane =
                oldOverlay?.lane
                ?? min(Timeline.maxOverlayLanes - 1, (cut.timeline.overlay.map(\.lane).max() ?? -1) + 1)
            cut.timeline.overlay.append(
                OverlayClip(
                    id: id, media: media, start: timestamp(0), duration: Double(end - first) / Double(fps),
                    x: oldOverlay?.x ?? 0, y: oldOverlay?.y ?? 0, width: oldOverlay?.width ?? 1,
                    height: oldOverlay?.height ?? 1, lane: lane))
            let build = try await CompositionBuilder.build(cut)
            let generator = AVAssetImageGenerator(asset: build.composition)
            generator.videoComposition = build.videoComposition
            generator.requestedTimeToleranceAfter = .zero
            generator.requestedTimeToleranceBefore = .zero
            func composed(_ i: Int) async throws -> CGImage {
                try await generator.image(at: CMTime(value: Int64(first + i), timescale: Int32(fps))).image
            }
            if single {
                try png(try await composed(0), to: output)
            } else {
                try await AlphaMovie.write(
                    to: output, size: size, fps: fps, count: end - first, frame: composed)
            }
        }
        return ["preview": output.path, "status": status(key), "frames": end - first]
    }
    func png(_ image: CGImage, to path: URL) throws {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw ClipToolError.io("PNG failed") }
        try data.write(to: path, options: .atomic)
    }
}
