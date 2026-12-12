import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore

@MainActor
public enum Exporter {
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
            throw SmidioError.exportFailed("Could not start an export session.")
        }
        session.videoComposition = build.videoComposition
        session.shouldOptimizeForNetworkUse = true
        let bits = Double(preset.videoBitsPerSecond + preset.audioBitsPerSecond)
        let bytes = Int64((build.duration * bits / 8.0 * 1.35).rounded(.up))
        session.fileLengthLimit = max(bytes, 1_500_000)
        do {
            try await session.export(to: outputURL, as: .mp4)
        } catch let error as SmidioError {
            throw error
        } catch {
            throw SmidioError.exportFailed(error.localizedDescription)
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
            parent.addSublayer(layer)
        }

        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parent
        )
    }

}
