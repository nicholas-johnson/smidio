import AVFoundation
import Foundation

/// Extracts a playable audio file from a video so the speech engine never opens the picture.
public enum AudioExtract {
    /// Writes the asset's audio as an m4a the speech engine can open. Video containers stay closed.
    /// `start` and `end` are seconds in the source. Omit them to export the whole file.
    public static func writeM4A(
        from source: URL,
        to destination: URL,
        start: Double? = nil,
        end: Double? = nil
    ) async throws {
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw ClipToolError.io("\(source.lastPathComponent) has no audio to transcribe.")
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ClipToolError.io("Could not read audio from \(source.lastPathComponent).")
        }
        if let start, let end, end > start {
            let rangeStart = CMTime(seconds: start, preferredTimescale: 600)
            let rangeDuration = CMTime(seconds: end - start, preferredTimescale: 600)
            session.timeRange = CMTimeRange(start: rangeStart, duration: rangeDuration)
        }
        do {
            try await session.export(to: destination, as: .m4a)
        } catch {
            throw ClipToolError.io(error.localizedDescription)
        }
    }
}
