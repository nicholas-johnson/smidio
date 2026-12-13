import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Project-relative media paths. A stored path starts with `media/`, has no `..`, and is not absolute.
public enum MediaPaths {
    /// Accepts a `media/...` path and rejects absolute paths and `..`.
    public static func normalize(_ path: String) throws -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClipToolError.mediaOutsideProject(path) }
        if trimmed.hasPrefix("/") { throw ClipToolError.mediaOutsideProject(path) }
        let parts = trimmed.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains("") else {
            throw ClipToolError.mediaOutsideProject(path)
        }
        guard parts.first == "media" else { throw ClipToolError.mediaOutsideProject(path) }
        return parts.joined(separator: "/")
    }

    /// The file URL for a project-relative media path. The result stays inside `root`.
    public static func resolve(_ relative: String, root: URL) throws -> URL {
        let normal = try normalize(relative)
        let root = root.standardizedFileURL
        let url = root.appendingPathComponent(normal).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard url.path.hasPrefix(rootPath) else { throw ClipToolError.mediaOutsideProject(relative) }
        return url
    }

    public static func isImageExtension(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp"].contains(ext)
    }
}

/// Reads images and video duration from files under a project folder.
public struct DiskMediaCatalog: MediaCatalog, Sendable {
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public func kind(of relativePath: String) async throws -> MediaKind {
        let url = try MediaPaths.resolve(relativePath, root: root)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ClipToolError.mediaNotFound(relativePath)
        }
        if MediaPaths.isImageExtension(url) {
            let size = ImageFiles.pixelSize(url) ?? (width: 0, height: 0)
            return .image(width: size.width, height: size.height)
        }
        return try await VideoProbe.kind(url: url, label: relativePath)
    }
}

/// Pixel size and bitmap for PNG, JPEG, HEIC, GIF, TIFF, BMP, and WebP.
public enum ImageFiles {
    public static func pixelSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }

    public static func cgImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

enum VideoProbe {
    static func kind(url: URL, label: String) async throws -> MediaKind {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw ClipToolError.unsupportedMedia(label) }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        if tracks.isEmpty {
            guard !audio.isEmpty else { throw ClipToolError.unsupportedMedia(label) }
            return .audio(duration: seconds)
        }
        return .video(duration: seconds, hasAudio: !audio.isEmpty)
    }
}
