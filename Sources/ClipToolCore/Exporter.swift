import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore

/// Renders the active timeline to an mp4. The default path is `exports/<preset>.mp4`, replacing a file already there.
@MainActor
public enum Exporter {
    /// `preset` overrides the frame for this render and is not saved. `output` replaces the default path.
    public static func export(project: Project, preset: Preset? = nil, to output: URL? = nil) async throws -> URL {
        var exportProject = project
        let preset = preset ?? project.timeline.preset
        exportProject.timeline.preset = preset
        let build = try await CompositionBuilder.build(exportProject)
        attachStills(build.stills, duration: build.duration, to: build.videoComposition, preset: preset)

        let outputURL: URL
        if let output {
            outputURL = output
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } else {
            let directory = project.root.appendingPathComponent("exports", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            outputURL = directory.appendingPathComponent("\(preset.rawValue).mp4")
        }
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        guard let session = AVAssetExportSession(
            asset: build.composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw ClipToolError.exportFailed("Could not start an export session.")
        }
        session.videoComposition = build.videoComposition
        session.audioMix = build.audioMix
        session.shouldOptimizeForNetworkUse = true
        let bits = Double(preset.videoBitsPerSecond + preset.audioBitsPerSecond)
        let bytes = Int64((build.duration * bits / 8.0 * 1.35).rounded(.up))
        session.fileLengthLimit = max(bytes, 1_500_000)
        do {
            try await session.export(to: outputURL, as: .mp4)
        } catch let error as ClipToolError {
            throw error
        } catch {
            throw ClipToolError.exportFailed(error.localizedDescription)
        }
        return outputURL
    }

    /// Core Animation's video-composition clock. Opacity is 1 only inside the still's window.
    static func attachStills(
        _ stills: [StillPlacement],
        duration: Double,
        to videoComposition: AVMutableVideoComposition,
        preset: Preset
    ) {
        let size = preset.pixelSize
        let parent = CALayer()
        let videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        videoLayer.frame = parent.bounds
        parent.beginTime = AVCoreAnimationBeginTimeAtZero
        parent.addSublayer(videoLayer)

        let ordered = stills.enumerated().sorted { lhs, rhs in
            if lhs.element.role != rhs.element.role { return lhs.element.role == .base }
            if lhs.element.lane != rhs.element.lane { return lhs.element.lane < rhs.element.lane }
            return lhs.offset < rhs.offset
        }.map(\.element)
        for still in ordered {
            guard let image = ImageFiles.cgImage(still.url) else { continue }
            let layer = CALayer()
            layer.contents = image
            layer.contentsGravity = .resize
            // The animation tool's origin is the bottom-left, unlike the timeline JSON.
            layer.frame = Geometry.pixelRect(still.rect, in: size, flipped: false)
            layer.opacity = 1
            layer.beginTime = AVCoreAnimationBeginTimeAtZero + still.start
            layer.duration = max(still.duration, 1.0 / 30.0)
            follow(still, with: layer, in: size)
            parent.addSublayer(layer)
        }

        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parent
        )
    }

    /// Moves a still's layer along its keyframes, so it slides with its split pane. The animation runs on the layer's own clock, which starts when the still does.
    private static func follow(_ still: StillPlacement, with layer: CALayer, in size: CGSize) {
        guard !still.keyframes.isEmpty else { return }
        let length = max(still.duration, 1.0 / 30.0)
        var times: [Double] = []
        var frames: [CGRect] = []
        for key in still.keyframes {
            let time = min(max((key.time - still.start) / length, 0), 1)
            let frame = Geometry.pixelRect(key.rect, in: size, flipped: false)
            if let last = times.last, time <= last {
                frames[frames.count - 1] = frame
            } else {
                times.append(time)
                frames.append(frame)
            }
        }
        // Key times have to run from 0 to 1. Hold the first and last rectangles out to the ends.
        if let first = times.first, first > 0 {
            times.insert(0, at: 0)
            frames.insert(frames[0], at: 0)
        }
        if let last = times.last, last < 1 {
            times.append(1)
            frames.append(frames[frames.count - 1])
        }
        guard times.count > 1 else { return }

        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = frames.map { NSValue(point: CGPoint(x: $0.midX, y: $0.midY)) }
        let bounds = CAKeyframeAnimation(keyPath: "bounds")
        bounds.values = frames.map { NSValue(rect: CGRect(origin: .zero, size: $0.size)) }
        for animation in [position, bounds] {
            animation.keyTimes = times.map { NSNumber(value: $0) }
            animation.calculationMode = .linear
            animation.beginTime = AVCoreAnimationBeginTimeAtZero
            animation.duration = length
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: animation.keyPath)
        }
    }

}
