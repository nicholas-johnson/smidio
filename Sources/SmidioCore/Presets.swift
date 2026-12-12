import CoreGraphics
import Foundation

public enum Fit: String, Sendable, Equatable {
    /// Letterbox the source inside the frame.
    case fit
    /// Crop the source so it covers the frame.
    case fill
}

/// `landscape` when the preset frame is wider than it is tall.
public enum Orientation: String, Codable, Sendable, Equatable {
    case landscape
    case portrait
}

/// Output frame. Every preset is 30 fps. YouTube letterboxes a 1920×1080 frame. Shorts and TikTok crop into 1080×1920.
public enum Preset: String, Codable, CaseIterable, Sendable, Equatable {
    case youtube
    case shorts
    case tiktok

    /// Render size in pixels.
    public var pixelSize: CGSize {
        switch self {
        case .youtube:
            CGSize(width: 1920, height: 1080)
        case .shorts, .tiktok:
            CGSize(width: 1080, height: 1920)
        }
    }

    /// Frame rate edits snap to.
    public var fps: Int { 30 }

    public var orientation: Orientation {
        pixelSize.width >= pixelSize.height ? .landscape : .portrait
    }

    public var fit: Fit {
        switch self {
        case .youtube:
            .fit
        case .shorts, .tiktok:
            .fill
        }
    }

    public var videoBitsPerSecond: Int { 8_000_000 }
    public var audioBitsPerSecond: Int { 192_000 }
}
